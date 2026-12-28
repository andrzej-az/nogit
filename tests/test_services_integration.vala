using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGitTests {

    private static bool has_status_entry (StatusSnapshot? snap, string path) {
        if (snap == null) return false;
        foreach (var e in snap.entries) {
            if (e.path == path) return true;
        }
        return false;
    }

    private static void test_app_services_end_to_end () {
        string cfg_dir;
        try {
            cfg_dir = GLib.DirUtils.make_tmp ("nogit-svc-cfg-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }

        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        var repo_file = GLib.File.new_for_path (repo);

        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var cli = new CliBackend ();
        var services = new AppServices (cli, settings, cfg_dir, 100, true);
        services.sessions.watch_debounce_ms = 60;
        services.sessions.watch_max_delay_ms = 250;

        // Acquire twice -> same session, recorded cleanly in registry.
        RepositorySession? s1 = null;
        RepositorySession? s2 = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (repo_file, null, (o, r) => {
                try { s1 = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            services.sessions.acquire.begin (repo_file, null, (o, r) => {
                try { s2 = services.sessions.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (s1 != null && s1 == s2);
        assert (services.registry.find_by_path (repo) != null);
        assert (WatchHelpers.wait_until (() => s1.head != null && s1.status != null, 3000));
        WatchHelpers.settle (120);

        // Exit Criterion 1: modify file on disk -> status_changed fires within debounce + 1s.
        int status_fires = 0;
        s1.status_changed.connect (() => { status_fires++; });
        rb.write_text (repo, "integration_edit.txt", "changed\n");
        assert (WatchHelpers.wait_until (() => {
            return status_fires >= 1 && has_status_entry (s1.status, "integration_edit.txt");
        }, 1500));

        // Exit Criterion 2: external commit & branch -> head_changed + refs_changed; .lock ignored.
        int head_fires = 0;
        int refs_fires = 0;
        s1.head_changed.connect (() => { head_fires++; });
        s1.refs_changed.connect (() => { refs_fires++; });
        rb.commit_file (repo, "integration_edit.txt", "committed\n", "Integration commit");
        rb.git (repo, { "branch", "int-branch" });
        assert (WatchHelpers.wait_until (() => {
            return head_fires >= 1 && refs_fires >= 1;
        }, 2000));

        // Settings git-path binding propagates cleanly.
        settings.git_path = "/custom/git/override";
        assert (cli.runner.git_path == "/custom/git/override");
        settings.git_path = "";

        // Releasing first ref keeps session alive; releasing second closes after grace.
        services.sessions.release (s1);
        WatchHelpers.settle (150);
        assert (!s1.closed);

        services.sessions.release (s2);
        assert (WatchHelpers.wait_until (() => s1.closed, 2000));

        services.shutdown ();
        assert (GLib.FileUtils.test (services.registry.file_path, GLib.FileTest.IS_REGULAR));

        rb.cleanup ();
        try {
            var dir = GLib.Dir.open (cfg_dir, 0);
            string? name;
            while ((name = dir.read_name ()) != null) {
                GLib.FileUtils.unlink (GLib.Path.build_filename (cfg_dir, name));
            }
            GLib.DirUtils.remove (cfg_dir);
        } catch (GLib.Error e) {
            // Ignore test tmp cleanup error.
        }
    }

    /* Stage 4.3: the branches panel follows branch changes made outside NoGit (watcher → session → VM). */
    private static void test_branches_panel_follows_external_branch () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        var cli = new CliBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (cli, settings, null, 0, true, false);
        services.sessions.watch_debounce_ms = 60;
        services.sessions.watch_max_delay_ms = 250;
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.refs != null, 3000));
        var vm = new BranchesPanelViewModel (session);
        assert (vm.local_branches.get_n_items () == 1);
        WatchHelpers.settle (200);
        rb.git (repo, { "branch", "topic/from-terminal" });
        assert (WatchHelpers.wait_until (() => vm.local_branches.get_n_items () == 2, 3000));
        var head = (BranchRow) vm.local_branches.get_item (0);
        assert (head.is_head && head.name == "main");
        vm.dispose_vm ();
        services.shutdown ();
        rb.cleanup ();
    }

    private static RepositorySession open_session_sync (AppServices services, string path) {
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (path), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (session != null);
        return session;
    }

    private static RepoTreeRow? find_tree_row (GLib.ListStore items, string path) {
        for (uint i = 0; i < items.get_n_items (); i++) {
            var row = (RepoTreeRow) items.get_item (i);
            if (!row.is_placeholder && row.kind != RepoTreeRowKind.GROUP && row.path == path) {
                return row;
            }
            var found = find_tree_row (row.children, path);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    private static bool has_top_level_row (GLib.ListStore items, string path) {
        for (uint i = 0; i < items.get_n_items (); i++) {
            var row = (RepoTreeRow) items.get_item (i);
            if (row.kind == RepoTreeRowKind.REPOSITORY && row.path == path) {
                return true;
            }
        }
        return false;
    }

    private static RepoTreeRow? find_tree_row_canon (GLib.ListStore items, string path, RepoTreeRowKind kind) {
        string canon = PathUtil.canonical_path (path);
        for (uint i = 0; i < items.get_n_items (); i++) {
            var row = (RepoTreeRow) items.get_item (i);
            if (!row.is_placeholder && row.kind == kind && row.path != "" && PathUtil.canonical_path (row.path) == canon) {
                return row;
            }
            var found = find_tree_row_canon (row.children, path, kind);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    /*
     * A linked worktree is not listed on its own: its repository is, with the worktree under it,
     * and a stray entry for it folds away. Closed repositories load their worktrees lazily.
     */
    private static void test_linked_worktree_folds_into_repository () {
        var rb = new RepoBuilder ();
        string app = rb.build_empty ();
        rb.commit_file (app, "a.txt", "a\n", "App");
        string login = app + "-login";
        rb.git (app, { "worktree", "add", "-q", "-b", "login", login });
        string lib = rb.build_empty ();
        rb.commit_file (lib, "l.txt", "l\n", "Lib");
        string lib_fix = lib + "-fix";
        rb.git (lib, { "worktree", "add", "-q", "-b", "fix", lib_fix });

        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        services.registry.add (lib);

        var linked = open_session_sync (services, login);
        assert (linked.info.is_worktree);
        assert (PathUtil.canonical_path (linked.info.main_worktree_root) == PathUtil.canonical_path (app));
        assert (services.registry.find_by_path (app) != null);
        assert (services.registry.find_by_path (login) == null);

        // A stray entry from an older build folds into the listed repository when opened again.
        services.registry.add (login);
        services.sessions.release (linked);
        linked = open_session_sync (services, login);
        assert (services.registry.find_by_path (login) == null);
        assert (services.registry.find_by_path (app) != null);

        // The window on the linked worktree: the repository row is shown, its worktree row is current.
        var panel = new RepositoriesPanelViewModel (services, linked);
        assert (!has_top_level_row (panel.root_items, login));
        assert (WatchHelpers.wait_until (() => {
            var r = find_tree_row_canon (panel.root_items, login, RepoTreeRowKind.WORKTREE);
            return r != null && r.shows_current;
        }, 8000));
        var app_row = find_tree_row_canon (panel.root_items, app, RepoTreeRowKind.REPOSITORY);
        assert (app_row != null && app_row.is_current && app_row.current_elsewhere && app_row.worktree_count == 2);
        var main_wt = find_tree_row_canon (panel.root_items, app, RepoTreeRowKind.WORKTREE);
        assert (main_wt != null && !main_wt.is_current);

        // A closed repository with worktrees loads them when its row opens.
        var lib_row = find_tree_row_canon (panel.root_items, lib, RepoTreeRowKind.REPOSITORY);
        assert (lib_row != null && !lib_row.is_current);
        assert (lib_row.children.get_n_items () == 1 && ((RepoTreeRow) lib_row.children.get_item (0)).is_placeholder);
        panel.set_row_expanded (lib_row, true);
        assert (WatchHelpers.wait_until (() => find_tree_row_canon (panel.root_items, lib_fix, RepoTreeRowKind.WORKTREE) != null, 8000));
        lib_row = find_tree_row_canon (panel.root_items, lib, RepoTreeRowKind.REPOSITORY);
        assert (lib_row.worktree_count == 2);
        var fix_row = find_tree_row_canon (panel.root_items, lib_fix, RepoTreeRowKind.WORKTREE);
        assert (fix_row.label == "fix" && !fix_row.is_own_worktree);
        // Only the window's repository offers "New worktree…".
        for (uint i = 0; i < lib_row.children.get_n_items (); i++) {
            assert (((RepoTreeRow) lib_row.children.get_item (i)).kind != RepoTreeRowKind.NEW_WORKTREE);
        }
        panel.dispose_vm ();
        services.shutdown ();
    }

    /*
     * Opening a submodule never adds it to the repository list (the same submodule, e.g. meta-yocto,
     * lives in many parents). Its window shows it under the listed parent instead.
     */
    private static void test_submodule_not_added_to_registry () {
        var rb = new RepoBuilder ();
        string leaf = rb.build_empty ();
        rb.commit_file (leaf, "l.txt", "l\n", "Leaf");
        string mid = rb.build_empty ();
        rb.commit_file (mid, "m.txt", "m\n", "Mid");
        rb.git (mid, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + leaf, "leaf" });
        rb.git (mid, { "commit", "-m", "Add leaf" });
        string top = rb.build_empty ();
        rb.commit_file (top, "t.txt", "t\n", "Top");
        rb.git (top, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + mid, "mid" });
        rb.git (top, { "-c", "protocol.file.allow=always", "submodule", "update", "--init", "--recursive" });
        rb.git (top, { "commit", "-m", "Add mid" });
        string mid_dir = Path.build_filename (top, "mid");
        string leaf_dir = Path.build_filename (mid_dir, "leaf");

        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);

        open_session_sync (services, top);
        assert (services.registry.find_by_path (top) != null);
        uint listed = services.registry.entries.get_n_items ();

        var mid_session = open_session_sync (services, mid_dir);
        assert (mid_session.info.is_submodule);
        var leaf_session = open_session_sync (services, leaf_dir);
        assert (leaf_session.info.is_submodule);
        assert (services.registry.entries.get_n_items () == listed);   // neither submodule was added
        assert (services.registry.find_by_path (mid_dir) == null);
        assert (services.registry.find_by_path (leaf_dir) == null);

        // A stray entry from an older build is removed when the submodule is opened again.
        services.registry.add (mid_dir);
        assert (services.registry.find_by_path (mid_dir) != null);
        services.sessions.release (mid_session);
        mid_session = open_session_sync (services, mid_dir);
        assert (services.registry.find_by_path (mid_dir) == null);

        // The submodule's window: no top-level row of its own; its row under the parent is current.
        var panel = new RepositoriesPanelViewModel (services, mid_session);
        assert (!has_top_level_row (panel.root_items, mid_dir));
        assert (WatchHelpers.wait_until (() => {
            var r = find_tree_row (panel.root_items, mid_dir);
            return r != null && r.is_current;
        }, 8000));
        var top_row = find_tree_row (panel.root_items, top);
        assert (top_row != null && !top_row.is_current && top_row.expanded);
        panel.dispose_vm ();

        // A nested submodule: the rows on the way to it open, and its own row is current.
        var nested_panel = new RepositoriesPanelViewModel (services, leaf_session);
        assert (!has_top_level_row (nested_panel.root_items, leaf_dir));
        assert (WatchHelpers.wait_until (() => {
            var r = find_tree_row (nested_panel.root_items, leaf_dir);
            return r != null && r.is_current;
        }, 8000));
        var mid_row = find_tree_row (nested_panel.root_items, mid_dir);
        assert (mid_row != null && mid_row.expanded && !mid_row.is_current);
        nested_panel.dispose_vm ();

        services.shutdown ();
        rb.cleanup ();
    }

    /* Stage 4.5: details, files and diffs of merge and root commits from real git. */
    private static void test_commit_panels_merge_and_root () {
        var rb = new RepoBuilder ();
        string repo = rb.build_branches_merge ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.refs != null && session.head != null, 3000));
        var graph = new GraphPanelViewModel (session, settings);
        assert (WatchHelpers.wait_until (() => !graph.loading && graph.row_count == 4, 3000));
        var merge = graph.commit_at (0);
        assert (merge.is_merge);
        Commit? root = null;
        for (int i = 0; i < graph.row_count; i++) {
            if (graph.commit_at (i).parents.size == 0) {
                root = graph.commit_at (i);
            }
        }
        assert (root != null);

        var details = new CommitDetailsViewModel (session);
        var files = new FilesPanelViewModel ();
        var changes = new ChangesPanelViewModel (session, settings);

        // Merge: changes against the first parent only.
        bool done1 = false;
        details.load_now.begin (merge, (o, r) => { details.load_now.end (r); done1 = true; });
        assert (WatchHelpers.wait_until (() => done1, 3000));
        assert (details.parents_text.has_prefix ("parents "));
        files.show_changes (merge.oid, details.details.changes);
        assert (files.files.get_n_items () == 1 && files.selected.path == "feat.txt");
        assert (files.selected.state_text == "Added");
        changes.show_file (merge.oid, files.selected);
        assert (WatchHelpers.wait_until (() => !changes.busy && changes.rows.size == 1, 3000));
        assert (changes.rows.get (0).kind == DiffRowKind.ADDED && changes.rows.get (0).right_text == "feature");

        // Root commit: every file added, "root commit".
        bool done2 = false;
        details.load_now.begin (root, (o, r) => { details.load_now.end (r); done2 = true; });
        assert (WatchHelpers.wait_until (() => done2, 3000));
        assert (details.parents_text == "root commit");
        files.show_changes (root.oid, details.details.changes);
        assert (files.files.get_n_items () == 1 && files.selected.path == "base.txt");
        changes.show_file (root.oid, files.selected);
        assert (WatchHelpers.wait_until (() => !changes.busy && changes.rows.size == 1
                                         && changes.rows.get (0).right_text == "base", 3000));

        changes.dispose_vm ();
        details.dispose_vm ();
        graph.dispose_vm ();
        services.shutdown ();
        rb.cleanup ();
    }

    /* Stage 4.6: the Working Tree lists follow edits and staging done outside NoGit. */
    private static void test_working_tree_follows_external_changes () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, true, false);
        services.sessions.watch_debounce_ms = 60;
        services.sessions.watch_max_delay_ms = 250;
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.status != null, 3000));
        var vm = new WorkingTreeViewModel (session);
        var changes = new ChangesPanelViewModel (session, settings);
        vm.notify["selected"].connect (() => { changes.show_working_file (vm.selected); });
        assert (vm.changed_count == 0 && vm.summary_text == "No changes" && vm.selected == null);
        WatchHelpers.settle (200);

        // Edit a tracked file: unstaged, index vs. working tree.
        rb.write_text (repo, "file.txt", "line 5\nline 6\n");
        assert (WatchHelpers.wait_until (() => vm.unstaged.get_n_items () == 1, 3000));
        assert (vm.selected != null && vm.selected.path == "file.txt" && vm.selected.state_text == "Modified");
        assert (WatchHelpers.wait_until (() => !changes.busy && changes.rows.size == 2, 3000));
        assert (changes.title == "Index vs. Working Tree — file.txt");
        assert (changes.rows.get (1).kind == DiffRowKind.ADDED && changes.rows.get (1).right_text == "line 6");

        // Stage it: moves to the staged list, HEAD vs. index.
        rb.git (repo, { "add", "file.txt" });
        assert (WatchHelpers.wait_until (() => vm.staged.get_n_items () == 1 && vm.unstaged.get_n_items () == 0, 3000));
        assert (vm.selected != null && vm.selected.staged && vm.staged_count == 1);
        assert (WatchHelpers.wait_until (() => !changes.busy && changes.title == "HEAD vs. Index — file.txt"
                                         && changes.rows.size == 2, 3000));

        // An untracked file shows its whole content as added.
        rb.write_text (repo, "notes.txt", "one\ntwo\n");
        assert (WatchHelpers.wait_until (() => vm.unstaged.get_n_items () == 1, 3000));
        var untracked = (WorkingFileRow) vm.unstaged.get_item (0);
        assert (untracked.is_untracked && untracked.state_text == "Untracked");
        assert (vm.changed_count == 2 && vm.summary_text == "2 changed files");
        vm.selected = untracked;
        assert (WatchHelpers.wait_until (() => !changes.busy && changes.title == "Untracked — notes.txt"
                                         && changes.rows.size == 2, 3000));
        assert (changes.rows.get (0).kind == DiffRowKind.ADDED && changes.rows.get (0).right_text == "one");

        changes.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();
        rb.cleanup ();
    }

    /* Stage 4.6: journal against a real upstream (2 ahead, 1 incoming). */
    private static void test_journal_real_upstream () {
        var rb = new RepoBuilder ();
        string repo = rb.build_upstream ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.refs != null && session.head != null, 3000));
        var vm = new JournalPanelViewModel (session);
        assert (WatchHelpers.wait_until (() => !vm.loading && vm.rows.get_n_items () == 4, 3000));
        assert (vm.branch_label == "▶ main" && vm.ahead == 2 && vm.incoming == 1);
        assert (vm.tracking_text == "+2 ahead · 1 incoming");
        string[] states = {};
        for (uint i = 0; i < vm.rows.get_n_items (); i++) {
            var row = (JournalRow) vm.rows.get_item (i);
            states += row.state;
            if (row.state == "common") {
                assert (row.commit.subject == "First");
            }
        }
        int ahead = 0;
        int incoming = 0;
        foreach (unowned string st in states) {
            if (st == "ahead") ahead++;
            if (st == "incoming") incoming++;
        }
        assert (ahead == 2 && incoming == 1 && states[states.length - 1] == "common");
        assert (((JournalRow) vm.rows.get_item (0)).is_head);

        // Stage 4.7: Standard window header and reflog from the same repository.
        var std = new StandardWindowViewModel (session);
        assert (std.head_pill_text == "▶ main" && std.ahead_behind == "+2-1" && std.push_count_text == "2");
        assert (std.status_text == "%s · HEAD %s · 2 ahead, 1 behind".printf (GLib.Path.get_basename (repo), session.head.oid.short_hex ()));
        var reflog = new ReflogListViewModel (session);
        assert (WatchHelpers.wait_until (() => !reflog.loading && reflog.rows.get_n_items () > 0, 3000));
        assert (((ReflogRow) reflog.rows.get_item (0)).selector == "HEAD@{0}");
        reflog.dispose_vm ();
        std.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();
        rb.cleanup ();
    }

    /* Stage 4.8: Compare, Index Editor, Blame (with line history) and scoped log on real git. */
    private static void test_tool_windows_real_git () {
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("tools");
        rb.git (repo, { "init" });
        rb.commit_file (repo, "f.txt", "x\nold\ny\nz\n", "Line two is old", "Alice");
        rb.commit_file (repo, "other.txt", "unrelated\n", "Unrelated file", "Dave");
        rb.commit_file (repo, "f.txt", "x\nmid\ny\nz\n", "Line two is mid", "Bob");
        rb.commit_file (repo, "f.txt", "x\nnew\ny\nz\n", "Line two is new", "Carol");
        // Staged: z -> Z; unstaged on top: y -> Y.
        rb.write_text (repo, "f.txt", "x\nnew\ny\nZ\n");
        rb.git (repo, { "add", "f.txt" });
        rb.write_text (repo, "f.txt", "x\nnew\nY\nZ\n");

        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.refs != null && session.head != null, 3000));
        var wt_target = new FileTarget ("f.txt");

        // Index Editor: one staged block (line 4), one unstaged block (line 3).
        var index = new IndexEditorViewModel (session, settings, wt_target);
        assert (WatchHelpers.wait_until (() => !index.busy && index.rows.size == 4, 3000));
        assert (index.staged_blocks.size == 1 && index.unstaged_blocks.size == 1);
        assert (index.rows[2].head_text == "y" && index.rows[2].index_text == "y" && index.rows[2].wt_text == "Y");
        assert (index.rows[2].unstaged_kind == DiffRowKind.MODIFIED && index.rows[2].staged_kind == DiffRowKind.CONTEXT);
        assert (index.rows[3].head_text == "z" && index.rows[3].index_text == "Z" && index.rows[3].wt_text == "Z");
        assert (index.summary_text == "1 staged · 1 unstaged hunks");
        index.dispose_vm ();

        // Compare a commit's file against its parent.
        var head_oid = session.head.oid;
        var compare = new CompareViewModel (session, settings, new FileTarget ("f.txt", null, head_oid));
        assert (WatchHelpers.wait_until (() => !compare.changes.busy && compare.changes.rows.size == 4, 3000));
        assert (compare.left_title == "Parent of " + head_oid.short_hex ());
        assert (compare.changes.rows.get (1).left_text == "mid" && compare.changes.rows.get (1).right_text == "new");
        assert (compare.summary_text == "1 change (~1)");
        compare.dispose_vm ();

        // Blame of the working tree: line 3 not committed, line 2 has three revisions.
        var blame = new BlameViewModel (session, wt_target);
        assert (WatchHelpers.wait_until (() => !blame.loading && blame.lines.get_n_items () == 4, 3000));
        var line3 = (BlameLineRow) blame.lines.get_item (2);
        assert (line3.uncommitted && line3.status == "M");
        blame.selected_line = 2;
        assert (WatchHelpers.wait_until (() => blame.line_history.get_n_items () == 3, 5000));
        assert (((LineRevision) blame.line_history.get_item (0)).text == "new");
        assert (((LineRevision) blame.line_history.get_item (1)).text == "mid");
        assert (((LineRevision) blame.line_history.get_item (2)).text == "old");
        assert (((LineRevision) blame.line_history.get_item (2)).author == "Alice");
        assert (blame.history_summary.has_prefix ("3 revisions"));
        // Blame parent: the version before Carol's commit.
        assert (blame.blame_parent ());
        assert (WatchHelpers.wait_until (() => !blame.loading && blame.revision != null
                                         && ((BlameLineRow) blame.lines.get_item (1)).text == "mid", 3000));
        blame.dispose_vm ();

        // Scoped log: Working Tree row at 0 (f.txt is dirty) + 3 commits touching f.txt; parent rewritten past other.txt.
        var graph = new GraphPanelViewModel (session, settings, "f.txt");
        assert (WatchHelpers.wait_until (() => !graph.loading && graph.row_count == 4, 3000));
        assert (graph.has_working_tree_row && graph.commit_count == 3);
        assert (graph.is_working_tree_at (0));
        var newest = graph.commit_at (1);
        var middle = graph.commit_at (2);
        var oldest = graph.commit_at (3);
        assert (Oid.equal (newest.parents.get (0), middle.oid));
        assert (Oid.equal (middle.parents.get (0), oldest.oid));
        graph.dispose_vm ();
        services.shutdown ();
        rb.cleanup ();
    }

    /* Stage 4.9: long status lists are cut, refreshes without changes keep the rows, activity text. */
    private static void test_status_limits_and_activity () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        for (int i = 0; i < 300; i++) {
            rb.write_text (repo, "new/n%04d.txt".printf (i), "x\n");
        }
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.status != null && session.refs != null, 3000));
        var wt = new WorkingTreeViewModel (session);
        assert (wt.unstaged.get_n_items () == 300);
        assert (wt.unstaged_hidden == 0 && wt.changed_count == 300);
        assert (wt.hidden_text == "");
        wt.filter_text = "n000";
        assert (wt.unstaged.get_n_items () == 10 && wt.unstaged_hidden == 0 && wt.hidden_text == "");
        wt.filter_text = "";

        // A refresh that changes nothing keeps the very same rows (no rebuild).
        var first_row = wt.unstaged.get_item (0);
        var branches = new BranchesPanelViewModel (session);
        var first_branch = branches.local_branches.get_item (0);
        bool refreshed = false;
        session.refreshed.connect (() => { refreshed = true; });
        session.request_refresh (RefreshScope.ALL);
        assert (WatchHelpers.wait_until (() => refreshed, 3000));
        assert (wt.unstaged.get_item (0) == first_row);
        assert (branches.local_branches.get_item (0) == first_branch);

        var status = new RepositoryStatusViewModel (session);
        assert (status.activity_text == "Ready");
        assert (status.title_for ("Log") == "%s - NoGit (Log)".printf (GLib.Path.get_basename (repo)));
        status.dispose_vm ();
        branches.dispose_vm ();
        wt.dispose_vm ();
        services.shutdown ();

        // A conflicted merge shows in the activity text.
        string merge_repo = rb.build_conflict_merge ();
        var services2 = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? merging = null;
        TestAsync.run ((done) => {
            services2.open_repository.begin (GLib.File.new_for_path (merge_repo), null, (o, r) => {
                try { merging = services2.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => merging.head != null && merging.state == RepoState.MERGING, 3000));
        var merge_status = new RepositoryStatusViewModel (merging);
        assert (merge_status.activity_text == "Merge in progress");
        merge_status.dispose_vm ();
        services2.shutdown ();
        rb.cleanup ();
    }

    /* Review fixes (5.2): the Stage dialog caps its rows and keeps them when nothing changed;
       trash helpers do not follow symlinks. */
    private static void test_stage_dialog_cap_and_trash_symlinks () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        for (int i = 0; i < 250; i++) {
            rb.write_text (repo, "many/f%04d.txt".printf (i), "x\n");
        }
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.status != null, 3000));
        var dlg = new StageDialogViewModel (session);
        assert (dlg.files.get_n_items () == 250);
        assert (dlg.hidden_count == 0 && !("not listed" in dlg.count_text));
        var first = dlg.files.get_item (0);
        bool refreshed = false;
        session.refreshed.connect (() => { refreshed = true; });
        session.request_refresh (RefreshScope.STATUS);
        assert (WatchHelpers.wait_until (() => refreshed, 3000));
        assert (dlg.files.get_item (0) == first);   // no rebuild without changes
        dlg.dispose_vm ();
        services.shutdown ();

        // A dangling symlink exists for the trash helpers and is removed itself, not its target.
        string link = GLib.Path.build_filename (repo, "dangling");
        NoGitTests.make_symlink (GLib.Path.build_filename (repo, "missing-target"), link);
        var link_file = GLib.File.new_for_path (link);
        assert (GioTrashService.exists_nofollow (link_file));
        var trash = new GioTrashService ();
        bool deleted = false;
        trash.delete_permanently.begin (link_file, null, (o, r) => {
            try { trash.delete_permanently.end (r); } catch (GLib.Error e) { error (e.message); }
            deleted = true;
        });
        assert (WatchHelpers.wait_until (() => deleted, 3000));
        assert (!GioTrashService.exists_nofollow (link_file));
        // A symlinked directory is removed as a link; its target's files stay.
        string target_dir = GLib.Path.build_filename (repo, "keepme");
        rb.write_text (repo, "keepme/inside.txt", "keep\n");
        string dir_link = GLib.Path.build_filename (repo, "dirlink");
        NoGitTests.make_symlink (target_dir, dir_link, true);
        deleted = false;
        trash.delete_permanently.begin (GLib.File.new_for_path (dir_link), null, (o, r) => {
            try { trash.delete_permanently.end (r); } catch (GLib.Error e) { error (e.message); }
            deleted = true;
        });
        assert (WatchHelpers.wait_until (() => deleted, 3000));
        assert (GLib.FileUtils.test (GLib.Path.build_filename (target_dir, "inside.txt"), GLib.FileTest.EXISTS));
        rb.cleanup ();
    }

    /* Review fix (5.3): a diff cut at the size limit cannot be staged line by line. */
    private static void test_truncated_diff_disables_hunks () {
        var rb = new RepoBuilder ();
        var big = new StringBuilder ();
        for (int i = 0; i < 400; i++) {
            big.append ("line %d of the file\n".printf (i));
        }
        string repo = rb.new_dir ("truncated");
        rb.git (repo, { "init" });
        rb.commit_file (repo, "f.txt", big.str, "base");
        rb.write_text (repo, "f.txt", big.str.replace ("line", "LINE"));
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        settings.max_diff_bytes = 2048;
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.status != null, 3000));
        var wt = new WorkingTreeViewModel (session);
        var changes = new ChangesPanelViewModel (session, settings);
        changes.show_working_file ((WorkingFileRow) wt.unstaged.get_item (0));
        assert (WatchHelpers.wait_until (() => !changes.busy && changes.rows.size > 0, 3000));
        assert (changes.truncated);
        assert (!changes.can_stage_hunk && !changes.can_revert_hunk);
        string? refusal = null;
        changes.refused.connect ((title, message) => { refusal = message; });
        bool done = false;
        changes.stage_rows.begin (0, 3, (o, r) => { changes.stage_rows.end (r); done = true; });
        assert (WatchHelpers.wait_until (() => done, 3000));
        assert (refusal != null && "size limit" in refusal);
        assert (rb.git (repo, { "diff", "--cached", "--name-only" }).strip () == "");   // nothing staged
        changes.dispose_vm ();
        wt.dispose_vm ();
        services.shutdown ();
        rb.cleanup ();
    }

    /* Lists over 500 rows replace their rows in chunks: a selection taken right after a refresh
     * must point at the right file in the new list (review: selection after chunked replace). */
    private static Gee.ArrayList<FileChange> big_change_list (int n, string? extra_front) {
        var l = new Gee.ArrayList<FileChange> ();
        if (extra_front != null) {
            l.add (new FileChange (ChangeKind.ADDED, extra_front, null, 0, 1, 0, false, "", "100644"));
        }
        for (int i = 0; i < n; i++) {
            l.add (new FileChange (ChangeKind.MODIFIED, "dir/file%04d.txt".printf (i), null, 0, 1, 1, false, "100644", "100644"));
        }
        return l;
    }

    private static bool files_selected_in_model (FilesPanelViewModel files) {
        var sel = files.selected;
        return sel != null && sel.position < files.files.get_n_items () && files.files.get_item (sel.position) == sel;
    }

    private static void test_files_reselect_across_chunked_replace () {
        var files = new FilesPanelViewModel ();
        files.show_changes (null, big_change_list (1000, null));
        assert (WatchHelpers.wait_until (() => files.files.get_n_items () == 1000, 3000));
        files.selected = files.files.get_item (300) as FileRow;

        // Same list again (refresh): the kept file, as a row of the new list.
        files.show_changes (null, big_change_list (1000, null));
        assert (files.selected != null && files.selected.path == "dir/file0300.txt");
        assert (WatchHelpers.wait_until (() => files.files.get_n_items () == 1000, 3000));
        assert (files.selected.path == "dir/file0300.txt" && files_selected_in_model (files));

        // One new file in front: still the same file, now at position 301.
        files.show_changes (null, big_change_list (1000, "aaa-new.txt"));
        assert (files.selected != null && files.selected.path == "dir/file0300.txt");
        assert (WatchHelpers.wait_until (() => files.files.get_n_items () == 1001, 3000));
        assert (files.selected.position == 301 && files_selected_in_model (files));
    }

    private static void test_working_tree_multiselect_across_chunked_replace () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        for (int i = 0; i < 600; i++) {
            rb.write_text (repo, "big/f%03d.txt".printf (i), "x\n");
        }
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.status != null && !session.is_refreshing, 5000));
        var vm = new WorkingTreeViewModel (session);
        assert (WatchHelpers.wait_until (() => vm.unstaged.get_n_items () == 600, 5000));

        // Select f100..f199, focus f150.
        var rows = new Gee.ArrayList<WorkingFileRow> ();
        for (uint i = 100; i < 200; i++) {
            rows.add ((WorkingFileRow) vm.unstaged.get_item (i));
        }
        var focus = (WorkingFileRow) vm.unstaged.get_item (150);
        assert (focus.path == "big/f150.txt");
        vm.select_rows (rows, focus);

        // A new file sorting first arrives with the next refresh; the list streams in again.
        rb.write_text (repo, "aaa-new.txt", "n\n");
        bool refreshed = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); refreshed = true; });
        assert (WatchHelpers.wait_until (() => refreshed && vm.unstaged.target_count () == 601, 5000));

        // Straight after the replace (rows still streaming): focus and selection are the same files.
        assert (vm.selected != null && vm.selected.path == "big/f150.txt");
        var sel_now = vm.selected_rows ();
        assert (sel_now.size == 100);
        foreach (var r in sel_now) {
            assert (r.path.has_prefix ("big/f1"));
        }

        // Once streamed: the focus row is the model's row at its new position.
        assert (WatchHelpers.wait_until (() => vm.unstaged.get_n_items () == 601, 5000));
        assert (vm.selected.position == 151 && vm.unstaged.get_item (151) == vm.selected);
        assert (vm.selected_rows ().size == 100);

        vm.dispose_vm ();
        services.shutdown ();
        rb.cleanup ();
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/services/integration/app_services_end_to_end", test_app_services_end_to_end);
        Test.add_func ("/services/integration/branches_panel_follows_external_branch", test_branches_panel_follows_external_branch);
        Test.add_func ("/services/integration/commit_panels_merge_and_root", test_commit_panels_merge_and_root);
        Test.add_func ("/services/integration/working_tree_follows_external_changes", test_working_tree_follows_external_changes);
        Test.add_func ("/services/integration/journal_real_upstream", test_journal_real_upstream);
        Test.add_func ("/services/integration/tool_windows_real_git", test_tool_windows_real_git);
        Test.add_func ("/services/integration/status_limits_and_activity", test_status_limits_and_activity);
        Test.add_func ("/services/integration/stage_dialog_cap_and_trash_symlinks", test_stage_dialog_cap_and_trash_symlinks);
        Test.add_func ("/services/integration/truncated_diff_disables_hunks", test_truncated_diff_disables_hunks);
        Test.add_func ("/services/integration/files_reselect_across_chunked_replace", test_files_reselect_across_chunked_replace);
        Test.add_func ("/services/integration/wt_multiselect_across_chunked_replace", test_working_tree_multiselect_across_chunked_replace);
        Test.add_func ("/services/integration/submodule_not_added_to_registry", test_submodule_not_added_to_registry);
        Test.add_func ("/services/integration/linked_worktree_folds_into_repository", test_linked_worktree_folds_into_repository);
        return Test.run ();
    }
}
