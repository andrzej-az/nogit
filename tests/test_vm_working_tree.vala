using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGitTests {


    private static CommitFileItem item_at (CommitDialogViewModel vm, uint i) {
        return (CommitFileItem) vm.files.get_item (i);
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
            // git's `/`-separated form, as the view model's paths are on every platform.
            return (root != null ? PathUtil.git_relative_path (root, file) : null) ?? (file.get_path () ?? "");
        }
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


    private static string run_git_capture (string dir, string argv_cmd) {
        try {
            string out_s, err_s;
            int st;
            bool ok = Process.spawn_command_line_sync ("git -C %s %s".printf (Shell.quote (dir), argv_cmd),
                                                       out out_s, out err_s, out st);
            assert (ok && st == 0);
            return out_s;
        } catch (GLib.Error e) {
            error ("git command failed: %s", e.message);
        }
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


    private static void select_only (WorkingTreeViewModel vm, WorkingFileRow[] rows) {
        var list = new Gee.ArrayList<WorkingFileRow> ();
        foreach (var r in rows) {
            list.add (r);
        }
        vm.select_rows (list, rows.length > 0 ? rows[0] : null);
    }

    private static bool menu_enabled (WorkingTreeViewModel vm, string id) {
        var e = FilesMenuModel.find (FilesMenuModel.build (vm), id);
        assert (e != null);
        return e.enabled;
    }

    private static string menu_ids (Gee.List<FileMenuSection> sections) {
        var sb = new GLib.StringBuilder ();
        foreach (var sec in sections) {
            sb.append ("|");
            foreach (var e in sec.entries) {
                sb.append (e.id).append (" ");
            }
        }
        return sb.str;
    }

    /* A commit's Files list has the Working Tree's file menu, with the working-tree items greyed. */
    private static void test_commit_files_menu () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var wt = new WorkingTreeViewModel (session);
        select_only (wt, { (WorkingFileRow) wt.unstaged.get_item (0) });

        var changes = new Gee.ArrayList<FileChange> ();
        changes.add (new FileChange (ChangeKind.MODIFIED, "src/app.c", null, 0, 1, 1, false, "100644", "100644"));
        changes.add (new FileChange (ChangeKind.DELETED, "old/gone.c", null, 0, 0, 3, false, "100644", "000000"));
        var f = new FilesPanelViewModel ();
        f.show_changes (null, changes);
        var app_c = f.files.target_row (0);
        var gone = f.files.target_row (1);
        assert (app_c != null && gone != null && f.selected == app_c);

        var sections = FilesMenuModel.build_for_commit (f, true);
        assert (menu_ids (sections) == menu_ids (FilesMenuModel.build (wt)));
        assert (sections.get (0).label == "Open from Working Tree");
        foreach (unowned string id in new string[] {
            "open_file", "reveal_file", "edit_file", "show_changes", "log", "blame", "investigate",
            "copy_name", "copy_path", "copy_relative_path"
        }) {
            assert (FilesMenuModel.find (sections, id).enabled);
        }
        foreach (unowned string id in new string[] {
            "commit", "stash_selection", "stage", "unstage", "index_editor", "rename", "conflict_solver",
            "resolve", "ignore", "discard", "remove", "delete"
        }) {
            assert (!FilesMenuModel.find (sections, id).enabled);
        }
        assert (FilesMenuModel.find (sections, "open_file").action == "files.open_commit_file");
        assert (FilesMenuModel.find (sections, "blame").action == "repo.blame");
        // No working tree: nothing to open or copy an absolute path of.
        var bare = FilesMenuModel.build_for_commit (f, false);
        assert (!FilesMenuModel.find (bare, "open_file").enabled && !FilesMenuModel.find (bare, "copy_path").enabled);
        assert (FilesMenuModel.find (bare, "copy_relative_path").enabled);

        // A file the commit deleted: no Blame or Investigate in that commit.
        f.selected = gone;
        sections = FilesMenuModel.build_for_commit (f, true);
        assert (!FilesMenuModel.find (sections, "blame").enabled && FilesMenuModel.find (sections, "log").enabled);

        // Several files: only the copy items; copying lists each file once.
        var both = new Gee.ArrayList<FileRow> ();
        both.add (app_c);
        both.add (gone);
        f.set_selection (both, app_c);
        assert (f.multi_selected && f.selected == app_c);
        sections = FilesMenuModel.build_for_commit (f, true);
        assert (!FilesMenuModel.find (sections, "show_changes").enabled && !FilesMenuModel.find (sections, "open_file").enabled);
        assert (FilesMenuModel.find (sections, "copy_name").enabled);
        assert (f.selected_text (SelectedTextKind.NAME) == "app.c\ngone.c");
        assert (f.selected_text (SelectedTextKind.RELATIVE_PATH) == "src/app.c\nold/gone.c");
        var root = File.new_for_path ("/w");  // "\w\src\app.c" on Windows
        assert (f.selected_text (SelectedTextKind.ABSOLUTE_PATH, root)
                == root.get_child ("src").get_child ("app.c").get_path () + "\n"
                   + root.get_child ("old").get_child ("gone.c").get_path ());
        wt.dispose_vm ();
        f.dispose_vm ();
        services.shutdown ();
    }

    /* The Working Tree file menu: which items apply to which selection; rename, ignore, copy helpers. */
    private static void test_files_menu_rules_and_helpers () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new WorkingTreeViewModel (session);
        var modified = (WorkingFileRow) vm.unstaged.get_item (0);
        var conflict = (WorkingFileRow) vm.unstaged.get_item (1);
        var untracked = (WorkingFileRow) vm.unstaged.get_item (3);
        assert (untracked.is_untracked && conflict.is_conflict && !modified.is_untracked);

        select_only (vm, { modified });
        var sections = FilesMenuModel.build (vm);
        assert (sections.size == 7 && sections.get (0).label == "Open from Working Tree");
        foreach (unowned string id in new string[] {
            "open_file", "reveal_file", "edit_file", "show_changes", "log", "blame", "investigate",
            "stash_selection", "index_editor", "rename", "remove", "copy_name", "copy_relative_path"
        }) {
            assert (menu_enabled (vm, id));
        }
        foreach (unowned string id in new string[] { "ignore", "conflict_solver", "resolve" }) {
            assert (!menu_enabled (vm, id));
        }

        select_only (vm, { conflict });
        assert (menu_enabled (vm, "conflict_solver") && menu_enabled (vm, "resolve"));
        var resolve = FilesMenuModel.find (FilesMenuModel.build (vm), "resolve");
        assert (resolve.children.size == 3);
        var ours = FilesMenuModel.find (FilesMenuModel.build (vm), "use_current");
        assert (ours.action == "repo.resolve_conflict");
        string tpath, tmode;
        ours.target.get ("(ss)", out tpath, out tmode);
        assert (tpath == conflict.path && tmode == "use_current");
        assert (!menu_enabled (vm, "rename") && !menu_enabled (vm, "index_editor"));

        select_only (vm, { untracked });
        assert (menu_enabled (vm, "ignore") && menu_enabled (vm, "rename"));
        assert (!menu_enabled (vm, "remove") && !menu_enabled (vm, "log") && !menu_enabled (vm, "blame"));

        // Several files: single-file items are off, list-wide items stay on.
        select_only (vm, { modified, untracked });
        foreach (unowned string id in new string[] { "open_file", "show_changes", "blame", "rename", "conflict_solver" }) {
            assert (!menu_enabled (vm, id));
        }
        assert (menu_enabled (vm, "stash_selection") && menu_enabled (vm, "copy_name"));
        assert (!menu_enabled (vm, "ignore") && !menu_enabled (vm, "remove"));
        assert (vm.selected_text (SelectedTextKind.NAME) == modified.name + "\n" + untracked.name);
        assert (vm.selected_text (SelectedTextKind.RELATIVE_PATH) == modified.path + "\n" + untracked.path);

        // Rename names and .gitignore patterns.
        assert (WorkingTreeViewModel.validate_new_name ("a/b.txt", "c.txt") == null);
        assert (WorkingTreeViewModel.validate_new_name ("a/b.txt", "b.txt") != null);
        assert (WorkingTreeViewModel.validate_new_name ("a/b.txt", "x/c.txt") != null);
        assert (WorkingTreeViewModel.validate_new_name ("a/b.txt", "  ") != null);
        var ig = new Gee.ArrayList<string> ();
        ig.add_all_array ({ "logs/run.log", "build/out", "#odd[1].txt" });
        var by_path = WorkingTreeViewModel.ignore_patterns (ig, IgnoreMode.PATH);
        assert (by_path.get (0) == "/logs/run.log" && by_path.get (1) == "/build/out");
        assert (by_path.get (2) == "/#odd\\[1].txt");
        var by_name = WorkingTreeViewModel.ignore_patterns (ig, IgnoreMode.NAME);
        assert (by_name.get (0) == "run.log" && by_name.get (2) == "\\#odd\\[1].txt");
        var by_ext = WorkingTreeViewModel.ignore_patterns (ig, IgnoreMode.EXTENSION);
        assert (by_ext.size == 3 && by_ext.get (0) == "*.log" && by_ext.get (1) == "/build/out" && by_ext.get (2) == "*.txt");

        // Rename a tracked file: staged as a rename.
        select_only (vm, { modified });
        string dir = GLib.Path.get_dirname (modified.path);
        OpOutcome? out_r = null;
        vm.rename_selected.begin ("renamed.html", (o, r) => { out_r = vm.rename_selected.end (r); });
        pump_until (() => out_r != null && !session.is_refreshing);
        assert (out_r.ok);
        bool found = false;
        foreach (var e in session.status.entries) {
            found = found || (e.path == dir + "/renamed.html" && e.orig_path == modified.path);
        }
        assert (found);

        vm.dispose_vm ();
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
        // The checks follow the index: the staged files are checked, the unstaged one is not.
        assert (item_at (vm, 0).checked && !item_at (vm, 1).checked && item_at (vm, 2).checked);
        assert (vm.summary_text == "2 of 3 files selected");
        assert (vm.checks_match_index ());
        item_at (vm, 1).checked = true;
        assert (!vm.checks_match_index () && vm.summary_text == "3 files (~3)");
        item_at (vm, 1).checked = false;
        assert (vm.checks_match_index ());

        vm.staged_mode = true;
        assert (vm.files.get_n_items () == 2);
        assert (item_at (vm, 0).status == FileStatus.ADDED);
        assert (item_at (vm, 1).status == FileStatus.ADDED);

        vm.message = "msg";
        assert (vm.can_commit);
        vm.set_all_checked (false);
        assert (!vm.can_commit && vm.summary_text == "0 of 2 files selected");
        vm.dispose_vm ();

        // Nothing staged: every file is checked, as before.
        var unstaged_only = new Gee.ArrayList<StatusEntry> ();
        unstaged_only.add (local.get (1));
        unstaged_only.add (new StatusEntry ("b.txt", null, FileStatus.UNMODIFIED, FileStatus.MODIFIED));
        var vm2 = new CommitDialogViewModel (unstaged_only, new Gee.ArrayList<StatusEntry> ());
        assert (item_at (vm2, 0).checked && item_at (vm2, 1).checked);
        assert (vm2.summary_text == "2 files (~2)" && !vm2.checks_match_index ());
        vm2.dispose_vm ();

        // Unchecked paths passed in win over the index.
        var unchecked = new Gee.HashSet<string> ();
        unchecked.add ("new.txt");
        var vm3 = new CommitDialogViewModel (local, staged, unchecked);
        assert (!item_at (vm3, 0).checked && !item_at (vm3, 1).checked && item_at (vm3, 2).checked);
        assert (!vm3.checks_match_index ());
        vm3.dispose_vm ();

        // A conflict is in the index but is not staged: it starts unchecked next to staged files.
        var with_conflict = new Gee.ArrayList<StatusEntry> ();
        with_conflict.add_all (local);
        var conflict = new StatusEntry ("conflict.txt", null, FileStatus.UNMERGED, FileStatus.UNMERGED,
                                        ConflictKind.BOTH_MODIFIED);
        with_conflict.add (conflict);
        var staged_and_conflict = new Gee.ArrayList<StatusEntry> ();
        staged_and_conflict.add_all (staged);
        staged_and_conflict.add (conflict);
        var vm4 = new CommitDialogViewModel (with_conflict, staged_and_conflict);
        assert (!item_at (vm4, 3).checked && vm4.checked_count == 2 && vm4.checks_match_index ());
        vm4.dispose_vm ();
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

            // 2. Working-tree target opens in edit mode by itself, marks dirty with "•", saves
            // preserving 0755 mode
            var cmp = new CompareViewModel (session, settings, new FileTarget ("run.sh"));
            pump_until (() => !cmp.changes.busy && cmp.editing);
            assert (cmp.can_edit && !cmp.dirty && !cmp.can_save);
            assert (cmp.editable_text == "#!/bin/sh\necho edited-wt\n");

            // No Edit switch: Unified and Compact show the read-only diff, Side by Side edits again.
            cmp.changes.unified = true;
            pump_until (() => !cmp.changes.busy && !cmp.editing);
            assert (cmp.can_edit);
            cmp.changes.unified = false;
            pump_until (() => !cmp.changes.busy && cmp.editing);
            cmp.changes.compact = true;
            pump_until (() => !cmp.changes.busy && !cmp.editing);
            assert ("Compact" in cmp.right_note);
            cmp.changes.compact = false;
            pump_until (() => !cmp.changes.busy && cmp.editing);
            assert (!cmp.dirty && !cmp.can_save);

            // Unsaved edits and Unified: the view asks; Cancel keeps editing, Discard leaves.
            int leave_asks = 0;
            cmp.leave_edit_requested.connect (() => { leave_asks++; });
            cmp.editable_text = "#!/bin/sh\necho unsaved\n";
            assert (cmp.dirty);
            cmp.changes.unified = true;
            assert (leave_asks == 1 && cmp.editing);
            bool? left_edit = null;
            cmp.finish_leave_edit.begin (0, (o, r) => { left_edit = cmp.finish_leave_edit.end (r); });
            pump_until (() => left_edit != null);
            assert (left_edit == false && cmp.editing && cmp.dirty && !cmp.changes.unified);
            cmp.changes.unified = true;
            assert (leave_asks == 2);
            left_edit = null;
            cmp.finish_leave_edit.begin (1, (o, r) => { left_edit = cmp.finish_leave_edit.end (r); });
            pump_until (() => left_edit != null);
            assert (left_edit == true && !cmp.editing && !cmp.dirty);
            string disk_text_before;
            FileUtils.get_contents (fpath, out disk_text_before);
            assert (disk_text_before == "#!/bin/sh\necho edited-wt\n");
            cmp.changes.unified = false;
            pump_until (() => !cmp.changes.busy && cmp.editing);
            assert (cmp.editable_text == "#!/bin/sh\necho edited-wt\n");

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


    private static WorkingFileRow status_row (RepositorySession session, string path, bool staged) {
        foreach (var e in session.status.entries) {
            if (e.path == path) {
                return new WorkingFileRow (e, staged);
            }
        }
        error ("no status entry for %s", path);
    }

    private static void test_worktree_edit_vm_edit_save_and_switch () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-wt-edit-vm-XXXXXX");
            run_git_sync (tmp, "init -q -b main");
            run_git_sync (tmp, "config user.name 'Test User'");
            run_git_sync (tmp, "config user.email 'test@example.com'");
            string a = Path.build_filename (tmp, "a.txt");
            string b = Path.build_filename (tmp, "b.txt");
            string c = Path.build_filename (tmp, "c.txt");
            string gone = Path.build_filename (tmp, "gone.txt");
            FileUtils.set_contents (a, "one\ntwo\nthree\n");
            FileUtils.set_contents (b, "alpha\nbeta\n");
            FileUtils.set_contents (c, "staged base\n");
            FileUtils.set_contents (gone, "bye\n");
            run_git_sync (tmp, "add .");
            run_git_sync (tmp, "commit -q -m init");
            FileUtils.set_contents (a, "one\nTWO\nthree\n");
            FileUtils.set_contents (b, "alpha\nBETA\n");
            FileUtils.set_contents (c, "staged change\n");
            run_git_sync (tmp, "add c.txt");
            FileUtils.remove (gone);
            FileUtils.set_contents (Path.build_filename (tmp, "new.txt"), "fresh\n");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (new NoGit.Git.CliBackend (), settings, null, 0, false, false);
            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            pump_until (() => session != null && session.status != null && !session.is_refreshing);

            var changes = new ChangesPanelViewModel (session, settings);
            var edit = new WorktreeEditViewModel (session, settings, changes);

            // Only an unstaged / untracked file that exists can be edited.
            changes.show_working_file (status_row (session, "c.txt", true));
            pump_until (() => !changes.busy);
            assert (changes.worktree_path == null && !edit.can_edit);
            changes.show_working_file (status_row (session, "gone.txt", false));
            pump_until (() => !changes.busy);
            assert (changes.worktree_path == null && !edit.can_edit);
            changes.show_working_file (status_row (session, "new.txt", false));
            pump_until (() => !changes.busy);
            assert (changes.worktree_path == "new.txt" && edit.can_edit);

            changes.show_working_file (status_row (session, "a.txt", false));
            pump_until (() => !changes.busy && changes.worktree_path == "a.txt");
            assert (edit.can_edit && changes.can_stage_hunk && changes.can_revert_hunk);

            // Editing locks stage / unstage / discard and switches to side by side.
            changes.unified = true;
            bool began = false;
            edit.begin_edit.begin ((o, r) => { assert (edit.begin_edit.end (r)); began = true; });
            pump_until (() => began);
            assert (edit.editing && !edit.dirty && edit.edit_path == "a.txt" && !changes.unified);
            assert (changes.patching_locked && !changes.can_stage_hunk && !changes.can_revert_hunk);

            edit.editable_text = "one\nTWO\nthree\nfour\n";
            assert (edit.dirty && edit.can_save);
            bool? saved = null;
            edit.save.begin ((o, r) => { saved = edit.save.end (r); });
            pump_until (() => saved != null && !changes.busy);
            assert (saved == true && edit.editing && !edit.dirty);
            string disk;
            FileUtils.get_contents (a, out disk);
            assert (disk == "one\nTWO\nthree\nfour\n");

            // Moving to another file with unsaved edits asks; discarding leaves the disk alone.
            edit.editable_text = "unsaved\n";
            string? asked = null;
            edit.switched_while_dirty.connect ((path) => { asked = path; });
            changes.show_working_file (status_row (session, "b.txt", false));
            pump_until (() => !changes.busy && changes.worktree_path == "b.txt");
            assert (asked == "a.txt" && edit.editing);
            bool switched = false;
            edit.finish_switch.begin (false, (o, r) => { assert (edit.finish_switch.end (r)); switched = true; });
            pump_until (() => switched && !changes.busy);
            assert (!edit.editing && !edit.dirty && edit.edit_path == "" && !changes.patching_locked);
            assert (changes.can_stage_hunk);
            FileUtils.get_contents (a, out disk);
            assert (disk == "one\nTWO\nthree\nfour\n");

            // Saving on switch writes the edits to the file that was being edited.
            began = false;
            edit.begin_edit.begin ((o, r) => { assert (edit.begin_edit.end (r)); began = true; });
            pump_until (() => began);
            edit.editable_text = "alpha\nBETA\ngamma\n";
            asked = null;
            changes.show_working_file (status_row (session, "a.txt", false));
            pump_until (() => !changes.busy && changes.worktree_path == "a.txt");
            assert (asked == "b.txt");
            switched = false;
            edit.finish_switch.begin (true, (o, r) => { assert (edit.finish_switch.end (r)); switched = true; });
            pump_until (() => switched && !changes.busy);
            assert (!edit.editing);
            FileUtils.get_contents (b, out disk);
            assert (disk == "alpha\nBETA\ngamma\n");

            // Clean edits just stop when the panel moves to a file that cannot be edited.
            began = false;
            edit.begin_edit.begin ((o, r) => { assert (edit.begin_edit.end (r)); began = true; });
            pump_until (() => began);
            asked = null;
            changes.show_working_file (status_row (session, "c.txt", true));
            pump_until (() => !changes.busy && changes.worktree_path == null);
            assert (asked == null && !edit.editing && !changes.patching_locked);

            edit.dispose_vm ();
            changes.dispose_vm ();
            services.shutdown ();
        } catch (GLib.Error e) {
            error ("Worktree edit VM test failed: %s", e.message);
        } finally {
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }

    private static void test_compare_roll_back_to_head () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-compare-rollback-XXXXXX");
            run_git_sync (tmp, "init -q -b main");
            run_git_sync (tmp, "config user.name 'Test User'");
            run_git_sync (tmp, "config user.email 'test@example.com'");
            string f = Path.build_filename (tmp, "f.txt");
            FileUtils.set_contents (f, "a\nb\nc\nd\ne\nf\n");
            run_git_sync (tmp, "add f.txt");
            run_git_sync (tmp, "commit -q -m init");
            // The index differs from HEAD too: roll back must restore HEAD's lines, not the index's.
            FileUtils.set_contents (f, "a\nB\nc\nd\ne\nf\n");
            run_git_sync (tmp, "add f.txt");
            FileUtils.set_contents (f, "a\nB\nc\nd\ne\nf\nadded\n");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (new NoGit.Git.CliBackend (), settings, null, 0, false, false);
            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            pump_until (() => session != null && session.status != null && !session.is_refreshing);

            // A commit target cannot be rolled back.
            var commit_cmp = new CompareViewModel (session, settings, new FileTarget ("f.txt", null, session.head.oid));
            pump_until (() => !commit_cmp.changes.busy);
            assert (commit_cmp.changes.patch_source == PatchSource.NONE && !commit_cmp.changes.can_revert_hunk);
            commit_cmp.dispose_vm ();

            var cmp = new CompareViewModel (session, settings, new FileTarget ("f.txt"));
            var ch = cmp.changes;
            pump_until (() => !ch.busy && ch.blocks.size == 2);
            assert (ch.patch_source == PatchSource.HEAD_WORKTREE);
            assert (ch.can_revert_hunk && !ch.can_stage_hunk && !ch.can_unstage_hunk);
            assert (ch.blocks.get (0).kind == DiffRowKind.MODIFIED && ch.blocks.get (1).kind == DiffRowKind.ADDED);

            OpOutcome? out1 = null;
            ch.revert_block.begin (0, (o, r) => { out1 = ch.revert_block.end (r); });
            pump_until (() => out1 != null && !ch.busy && ch.blocks.size == 1);
            assert (out1.ok);
            string disk;
            FileUtils.get_contents (f, out disk);
            assert (disk == "a\nb\nc\nd\ne\nf\nadded\n");

            OpOutcome? out2 = null;
            ch.revert_block.begin (0, (o, r) => { out2 = ch.revert_block.end (r); });
            pump_until (() => out2 != null && !ch.busy && ch.blocks.size == 0);
            assert (out2.ok);
            FileUtils.get_contents (f, out disk);
            assert (disk == "a\nb\nc\nd\ne\nf\n");
            // Only the working tree changed: the staged edit is still in the index.
            assert ("+B" in run_git_capture (tmp, "diff --cached"));

            cmp.dispose_vm ();
            services.shutdown ();
        } catch (GLib.Error e) {
            error ("Compare roll back test failed: %s", e.message);
        } finally {
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }

    private static void test_changes_panel_select_block_at_row () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);
        var wt = new WorkingTreeViewModel (session);
        var changes = new ChangesPanelViewModel (session, settings);
        changes.show_working_file ((WorkingFileRow) wt.unstaged.get_item (0));
        pump_until (() => !changes.busy);
        assert (changes.blocks.size > 1);
        var second = changes.blocks.get (1);
        changes.select_block_at_row (second.last_row);
        assert (changes.current_block == 1 && changes.block_at_row (second.first_row) == 1);
        int context_row = -1;
        for (int r = 0; r < changes.rows.size; r++) {
            if (changes.rows.get (r).kind == DiffRowKind.CONTEXT) {
                context_row = r;
                break;
            }
        }
        assert (context_row >= 0);
        changes.select_block_at_row (context_row);
        assert (changes.current_block == -1);
        changes.dispose_vm ();
        wt.dispose_vm ();
        services.shutdown ();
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
            NoGitTests.make_symlink ("initial-target", Path.build_filename (tmp, "ext_link.txt"));
            run_git_sync (tmp, "add ext_link.txt big.txt");
            run_git_sync (tmp, "commit -q -m 'base'");
            FileUtils.unlink (Path.build_filename (tmp, "ext_link.txt"));
            NoGitTests.make_symlink (outside_file, Path.build_filename (tmp, "ext_link.txt"));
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
        // Working-tree rows first (src/app.vala, notes.tmp), then the 4 staged rows.
        assert (files.files.is_working && files.files.section_split () == 2);
        for (uint i = 0; i < files.files.get_n_items (); i++) {
            var r = (FileRow) files.files.get_item (i);
            assert (r.working_row.staged == (i >= 2));
        }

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
        assert (!files.files.is_working && files.files.section_split () == 0);

        details.dispose_vm ();
        services.shutdown ();
    }

    private static Gee.List<DiffRow> make_test_rows (int n, int[] changed_indices) {
        var changed = new Gee.HashSet<int> ();
        foreach (int idx in changed_indices) {
            changed.add (idx);
        }
        var rows = new Gee.ArrayList<DiffRow> ();
        for (int i = 0; i < n; i++) {
            if (changed.contains (i)) {
                rows.add (new DiffRow (DiffRowKind.MODIFIED, i + 1, "old %d".printf (i), i + 1, "new %d".printf (i)));
            } else {
                rows.add (new DiffRow (DiffRowKind.CONTEXT, i + 1, "ctx %d".printf (i), i + 1, "ctx %d".printf (i)));
            }
        }
        return rows;
    }

    private static void test_diff_folds () {
        // 1. Change at top (0), middle (100), bottom (199) of a 200-row file with context 3
        var rows1 = make_test_rows (200, { 0, 100, 199 });
        var f1 = DiffFolds.compute (rows1, 3, 4);
        assert (f1.size == 2);
        assert (f1.get (0).first_row == 4 && f1.get (0).last_row == 96);
        assert (f1.get (1).first_row == 104 && f1.get (1).last_row == 195);

        // 2. Leading and trailing runs keep no rows at the file edge
        var rows2 = make_test_rows (200, { 10, 189 });
        var f2 = DiffFolds.compute (rows2, 3, 4);
        assert (f2.size == 3);
        assert (f2.get (0).first_row == 0 && f2.get (0).last_row == 6);
        assert (f2.get (1).first_row == 14 && f2.get (1).last_row == 185);
        assert (f2.get (2).first_row == 193 && f2.get (2).last_row == 199);

        // 3. Run shorter than 2*context + min_fold (3+4+3 = 10) is not folded
        var rows_short = make_test_rows (11, { 0, 10 }); // 9 context rows: [1..9] -> 4..6 (len 3 < 4)
        assert (DiffFolds.compute (rows_short, 3, 4).size == 0);
        var rows_exact = make_test_rows (12, { 0, 11 }); // 10 context rows: [1..10] -> 4..7 (len 4 >= 4)
        var f_exact = DiffFolds.compute (rows_exact, 3, 4);
        assert (f_exact.size == 1 && f_exact.get (0).first_row == 4 && f_exact.get (0).last_row == 7);

        // 4. Context 0 hides everything between changes (>= min_fold)
        var f_ctx0 = DiffFolds.compute (rows1, 0, 4);
        assert (f_ctx0.size == 2);
        assert (f_ctx0.get (0).first_row == 1 && f_ctx0.get (0).last_row == 99);
        assert (f_ctx0.get (1).first_row == 101 && f_ctx0.get (1).last_row == 198);

        // 5. No blocks -> no folds; single-row file -> no folds; context larger than run -> no folds
        var rows_no_changes = make_test_rows (50, {});
        assert (DiffFolds.compute (rows_no_changes, 3, 4).size == 0);
        var rows_single = make_test_rows (1, { 0 });
        assert (DiffFolds.compute (rows_single, 3, 4).size == 0);
        var rows_large_ctx = make_test_rows (30, { 0, 29 }); // 28 context rows < 2*20 + 4
        assert (DiffFolds.compute (rows_large_ctx, 20, 4).size == 0);

        // 6. Unified variant never hides @@ or \ No newline lines (including \ in middle of hunk)
        var u_sb = new GLib.StringBuilder ();
        u_sb.append ("@@ -1,30 +1,30 @@\n"); // line 0
        for (int i = 0; i < 10; i++) {
            u_sb.append (" ctx\n");           // lines 1..10
        }
        u_sb.append ("-old\n+new\n");         // lines 11..12
        for (int i = 0; i < 12; i++) {
            u_sb.append (" ctx\n");           // lines 13..24
        }
        u_sb.append ("\\ No newline at end of file\n"); // line 25
        var fu = DiffFolds.compute_unified (u_sb.str, 3, 4);
        assert (fu.size == 2);
        assert (fu.get (0).first_row == 1 && fu.get (0).last_row == 7);
        assert (fu.get (1).first_row == 16 && fu.get (1).last_row == 24);
        foreach (var uf in fu) {
            assert (uf.first_row != 0 && uf.last_row != 25);
        }

        // 7. ChangesPanelViewModel compact toggle, visible_fraction, and staging with compact=true
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);

        var wt = new WorkingTreeViewModel (session);
        var vm = new ChangesPanelViewModel (session, settings);
        assert (!vm.compact);
        assert (vm.folds.size == 0);

        // Load a working-tree file and verify staging a block works identically in compact mode
        var target = find_row (wt.unstaged, "console/web/templates/propulsion.html");
        assert (target != null);
        vm.show_working_file (target);
        pump_until (() => vm.rows.size > 0);
        int full_rows = vm.rows.size;
        int full_blocks = vm.blocks.size;
        assert (full_blocks > 0);

        vm.compact = true;
        assert (vm.rows.size == full_rows);
        assert (vm.blocks.size == full_blocks);
        // With context=0, propulsion.html has context runs >= 4 so folds are produced.
        settings.diff_context_lines = 0;
        assert (vm.folds.size > 0);
        double vf0 = vm.visible_fraction (0);
        double vf_end = vm.visible_fraction (vm.rows.size);
        assert (vf0 >= 0.0 && vf0 <= 1.0);
        assert (vf_end >= 0.99 && vf_end <= 1.01);
        settings.diff_context_lines = 3;

        // Stage first block while compact=true and verify staged diff contains its change
        bool staged_done = false;
        vm.stage_block.begin (0, (o, r) => {
            var res = vm.stage_block.end (r);
            assert (res.ok);
            staged_done = true;
        });
        pump_until (() => staged_done);
        var staged_row = find_row (wt.staged, "console/web/templates/propulsion.html");
        assert (staged_row != null);

        wt.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();
    }

    private static int hidden_lines (Gee.List<DiffFold> folds) {
        int n = 0;
        foreach (var f in folds) {
            n += f.line_count;
        }
        return n;
    }

    /* WORKTREE_VS_INDEX-shaped rows: 3 added lines at rows 10..12 (when `with_added`), one
     * modified row at 80; context rows have old/new numbers like a real diff. */
    private static Gee.List<DiffRow> make_numbered_rows (bool with_added) {
        var rows = new Gee.ArrayList<DiffRow> ();
        int old_no = 1;
        int new_no = 1;
        for (int i = 0; i < 100; i++) {
            if (with_added && i >= 10 && i <= 12) {
                rows.add (new DiffRow (DiffRowKind.ADDED, -1, null, new_no, "add"));
                new_no++;
            } else if (i == 80) {
                rows.add (new DiffRow (DiffRowKind.MODIFIED, old_no, "a", new_no, "b"));
                old_no++;
                new_no++;
            } else {
                rows.add (new DiffRow (DiffRowKind.CONTEXT, old_no, "c", new_no, "c"));
                old_no++;
                new_no++;
            }
        }
        return rows;
    }

    private static void test_fold_reveal_state () {
        // 1. Rebase after staging the added lines: the index (old side) shifts by 3 below them,
        //    the worktree (new side) does not.
        var before = make_numbered_rows (true);
        var state = new FoldRevealState ();
        for (int r = 40; r <= 49; r++) {
            state.reveal (before.get (r));
        }
        assert (state.size == 10);
        state.reveal (before.get (10));   // added rows are never stored
        assert (state.size == 10);

        var after = make_numbered_rows (false);
        var by_new = new FoldRevealState ();
        var by_both = new FoldRevealState ();
        var by_old = new FoldRevealState ();
        for (int r = 40; r <= 49; r++) {
            by_new.reveal (before.get (r));
            by_both.reveal (before.get (r));
            by_old.reveal (before.get (r));
        }
        by_new.rebase (after, FoldAnchorSide.NEW);
        by_both.rebase (after, FoldAnchorSide.BOTH);
        by_old.rebase (after, FoldAnchorSide.OLD);
        for (int r = 0; r < after.size; r++) {
            // Anchored on the unchanged side, exactly the same lines stay revealed.
            assert (by_new.is_revealed (after.get (r)) == (r >= 40 && r <= 49));
        }
        assert (by_both.is_empty);                       // both numbers no longer match
        assert (by_old.is_revealed (after.get (37)));    // wrong side: shifted by 3
        assert (!by_old.is_revealed (after.get (49)));

        // 2. Unchanged reload keeps the lines; a row that is not context never matches.
        var same = new FoldRevealState ();
        same.reveal (before.get (45));
        same.rebase (before, FoldAnchorSide.BOTH);
        assert (same.is_revealed (before.get (45)) && same.size == 1);

        // 3. Visible folds split around revealed lines; nothing revealed keeps the folds.
        var rows = make_test_rows (40, { 39 });
        var folds = new Gee.ArrayList<DiffFold> ();
        folds.add (new DiffFold (0, 30));
        var st = new FoldRevealState ();
        var v0 = DiffFolds.visible (folds, rows, st);
        assert (v0.size == 1 && v0.get (0).first_row == 0 && v0.get (0).last_row == 30);
        for (int r = 10; r <= 14; r++) {
            st.reveal (rows.get (r));
        }
        var v1 = DiffFolds.visible (folds, rows, st);
        assert (v1.size == 2);
        assert (v1.get (0).first_row == 0 && v1.get (0).last_row == 9);
        assert (v1.get (1).first_row == 15 && v1.get (1).last_row == 30);

        // 4. Reveal ranges: 20 lines from the top or bottom, or all.
        int a, b;
        DiffFolds.reveal_range (new DiffFold (5, 104), FoldReveal.TOP, out a, out b);
        assert (a == 5 && b == 24);
        DiffFolds.reveal_range (new DiffFold (5, 104), FoldReveal.BOTTOM, out a, out b);
        assert (a == 85 && b == 104);
        DiffFolds.reveal_range (new DiffFold (5, 14), FoldReveal.TOP, out a, out b);
        assert (a == 5 && b == 14);
        DiffFolds.reveal_range (new DiffFold (5, 104), FoldReveal.ALL, out a, out b);
        assert (a == 5 && b == 104);

        // 5. Unified context lines map to CONTEXT rows in order; a count mismatch gives none.
        var urows = make_test_rows (5, { 2 });
        var map = DiffFolds.unified_context_rows ("@@ -1,5 +1,5 @@\n c0\n c1\n-o\n+n\n c3\n c4\n", urows);
        assert (map.length == 7);
        assert (map[0] == -1 && map[1] == 0 && map[2] == 1 && map[3] == -1 && map[4] == -1);
        assert (map[5] == 3 && map[6] == 4);
        assert (DiffFolds.unified_context_rows ("@@ -1 +1 @@\n c0\n", urows).length == 0);

        // 6. View model: revealing is shared by both modes, kept on reload, reset for another file.
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        settings.diff_context_lines = 0;
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);
        var wt = new WorkingTreeViewModel (session);
        var vm = new ChangesPanelViewModel (session, settings);
        vm.compact = true;
        string PROP = "console/web/templates/propulsion.html";
        string OTHER = "console/docs/console.md";
        vm.show_working_file (find_row (wt.unstaged, PROP));
        pump_until (() => vm.file_path == PROP && !vm.busy && vm.rows.size > 0);
        assert (vm.folds.size > 0 && vm.unified_folds.size > 0);
        assert (hidden_lines (vm.visible_folds) == hidden_lines (vm.folds));
        int side_hidden = hidden_lines (vm.folds);
        int uni_hidden = hidden_lines (vm.unified_folds);

        int folds_signals = 0;
        ulong sig = vm.folds_changed.connect (() => folds_signals++);
        vm.reveal_fold (false, 0, FoldReveal.ALL);
        assert (folds_signals == 1);
        int revealed = side_hidden - hidden_lines (vm.visible_folds);
        assert (revealed == vm.folds.get (0).line_count);
        // The same lines are shown in unified mode.
        assert (uni_hidden - hidden_lines (vm.visible_unified_folds) == revealed);
        vm.reveal_fold (false, 99, FoldReveal.ALL);      // out of range: ignored
        assert (folds_signals == 1);
        vm.disconnect (sig);

        // Unified-mode reveal maps back to rows, so side-by-side follows.
        vm.unified = true;
        if (vm.visible_unified_folds.size > 0) {
            int before_side = hidden_lines (vm.visible_folds);
            vm.reveal_fold (true, 0, FoldReveal.TOP);
            assert (hidden_lines (vm.visible_folds) < before_side);
        }
        vm.unified = false;
        int kept = hidden_lines (vm.visible_folds);

        bool reloaded = false;
        vm.reload.begin ((o, r) => { vm.reload.end (r); reloaded = true; });
        pump_until (() => reloaded && !vm.busy);
        assert (hidden_lines (vm.visible_folds) == kept);

        vm.show_working_file (find_row (wt.unstaged, OTHER));
        pump_until (() => vm.file_path == OTHER && !vm.busy);
        vm.show_working_file (find_row (wt.unstaged, PROP));
        pump_until (() => vm.file_path == PROP && !vm.busy && vm.rows.size > 0);
        assert (hidden_lines (vm.visible_folds) == hidden_lines (vm.folds));

        wt.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();
    }


    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/viewmodels/working_tree", test_working_tree);
        Test.add_func ("/viewmodels/files_menu_rules_and_helpers", test_files_menu_rules_and_helpers);
        Test.add_func ("/viewmodels/commit_files_menu", test_commit_files_menu);
        Test.add_func ("/viewmodels/working_tree_stage_unstage_discard",
            test_working_tree_stage_unstage_discard_and_selection);
        Test.add_func ("/viewmodels/status_vm_operation_feedback", test_status_vm_operation_feedback);
        Test.add_func ("/viewmodels/commit_dialog_local_mode_uses_index_status",
            test_commit_dialog_local_mode_uses_index_status);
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
        Test.add_func ("/viewmodels/worktree_edit_vm_edit_save_and_switch", test_worktree_edit_vm_edit_save_and_switch);
        Test.add_func ("/viewmodels/changes_panel_select_block_at_row", test_changes_panel_select_block_at_row);
        Test.add_func ("/viewmodels/compare_roll_back_to_head", test_compare_roll_back_to_head);
        Test.add_func ("/viewmodels/index_merge", test_index_merge);
        Test.add_func ("/viewmodels/working_tree_details_and_files", test_working_tree_details_and_files_vm);
        Test.add_func ("/viewmodels/diff_folds", test_diff_folds);
        Test.add_func ("/viewmodels/fold_reveal_state", test_fold_reveal_state);

        return Test.run ();
    }
}
