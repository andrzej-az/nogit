using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGitTests {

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
        assert (vm.group_summaries.get_n_items () == 3);
        assert (((BranchGroupRow) vm.group_summaries.get_item (0)).label == "origin (5)");
        assert (((BranchGroupRow) vm.group_summaries.get_item (1)).label == "Tags (5)");
        assert (((BranchGroupRow) vm.group_summaries.get_item (2)).label == "Stashes (2)");

        int visibility_changes = 0;
        vm.graph_visibility_changed.connect (() => { visibility_changes++; });
        develop.visible_in_graph = false;
        assert (visibility_changes == 1 && vm.graph_filter.exception_map ().has_key ("refs/heads/develop"));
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


    /* ---- worktrees (Task 3) ---- */

    private static OpOutcome wt_vm_add (RepositorySession session, WorktreeAddRequest req, string? color = null) {
        OpOutcome? out_ = null;
        session.operations.worktree_add.begin (req, null, color, false, (o, r) => { out_ = session.operations.worktree_add.end (r); });
        pump_until (() => out_ != null);
        return out_;
    }

    private static void wt_vm_refresh (RepositorySession session) {
        bool done = false;
        session.worktrees.refresh.begin ((o, r) => { session.worktrees.refresh.end (r); done = true; });
        pump_until (() => done);
    }

    private static FakeRepoState wt_vm_state (FakeGitBackend fake, string path) {
        RepoInfo? info = null;
        fake.open.begin (File.new_for_path (path), null, (o, r) => {
            try { info = fake.open.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => info != null);
        return fake.state_for (info);
    }

    private static void wt_vm_dirty (FakeGitBackend fake, string path, int files) {
        var st = wt_vm_state (fake, path);
        for (int i = 0; i < files; i++) {
            st.worktree_files.set ("new-%02d.txt".printf (i), new GLib.Bytes ("x\n".data));
        }
        st.rebuild_status ();
    }

    private static string wt_vm_ids (GLib.ListModel rows) {
        var sb = new GLib.StringBuilder ();
        for (uint i = 0; i < rows.get_n_items (); i++) {
            if (sb.len > 0) {
                sb.append_c (',');
            }
            sb.append (((WorktreeRow) rows.get_item (i)).folder);
        }
        return sb.str;
    }

    /* main (current) + alpha (develop) + zeta (locked) + agent s1 + a missing one. */
    private static RepositorySession wt_vm_setup (AppServices services) {
        services.settings.ai_worktree_root = "/demo/agent-root";
        var session = open_demo_session (services);
        assert (wt_vm_add (session, new WorktreeAddRequest.new_branch (File.new_for_path ("/demo/features-odyssey-zeta"), "zeta")).ok);
        assert (wt_vm_add (session, new WorktreeAddRequest.existing_branch (File.new_for_path ("/demo/features-odyssey-alpha"), "develop"), "orange").ok);
        assert (wt_vm_add (session, new WorktreeAddRequest.new_branch (File.new_for_path ("/demo/agent-root/features-odyssey/s1"), "agent-x")).ok);
        OpOutcome? lk = null;
        session.operations.worktree_lock.begin ("/demo/features-odyssey-zeta", "usb disk", (o, r) => { lk = session.operations.worktree_lock.end (r); });
        pump_until (() => lk != null);
        assert (lk.ok);
        var st = ((FakeGitBackend) services.raw_backend).primary_state;
        st.worktrees.add (new WorktreeInfo (File.new_for_path ("/demo/features-odyssey-gone"), st.head.oid, "gone-branch",
                                            false, false, false, false, null, true, "gitdir file points to non-existent location",
                                            "features-odyssey-gone"));
        wt_vm_refresh (session);
        return session;
    }

    private static void test_worktree_switcher_vm () {
        var services = demo_like_services ();
        var single = open_demo_session (services);
        var lone = new WorktreeSwitcherViewModel (single);
        pump_until (() => single.worktrees.loaded);
        // One worktree: the button shows only the branch.
        assert (lone.label == "feature/2284-keyboard-command-shortcuts");
        lone.dispose_vm ();
        services.shutdown ();

        services = demo_like_services ();
        var session = wt_vm_setup (services);
        var vm = new WorktreeSwitcherViewModel (session);
        assert (vm.total_count == 5);
        // Current (main) first, then by folder name, missing last.
        assert (wt_vm_ids (vm.rows) == "features-odyssey,features-odyssey-alpha,features-odyssey-zeta,s1,features-odyssey-gone");
        assert (vm.label == "feature/2284-keyboard-command-shortcuts in features-odyssey");
        assert (vm.color == "blue");
        assert (vm.stale_count == 1);
        assert (!vm.can_switch ((WorktreeRow) vm.rows.get_item (0)));
        assert (vm.can_switch ((WorktreeRow) vm.rows.get_item (1)));
        assert (!vm.can_switch ((WorktreeRow) vm.rows.get_item (4)));

        // Filter by folder, branch and path, case-insensitively.
        vm.filter = "ALPHA";
        assert (wt_vm_ids (vm.rows) == "features-odyssey-alpha");
        vm.filter = "develop";
        assert (wt_vm_ids (vm.rows) == "features-odyssey-alpha");
        vm.filter = "/demo/agent-root";
        assert (wt_vm_ids (vm.rows) == "s1");
        vm.filter = "no such thing";
        assert (vm.rows.get_n_items () == 0 && vm.total_count == 5);
        vm.filter = "";
        assert (vm.rows.get_n_items () == 5);
        vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_worktrees_panel_vm () {
        var services = demo_like_services ();
        var fake = (FakeGitBackend) services.raw_backend;
        var session = wt_vm_setup (services);
        var vm = new WorktreesPanelViewModel (session);
        assert (wt_vm_ids (vm.rows) == "features-odyssey,features-odyssey-alpha,features-odyssey-zeta,s1,features-odyssey-gone");
        var main = vm.row_for_path ("/demo/features-odyssey");
        var alpha = vm.row_for_path ("/demo/features-odyssey-alpha");
        var zeta = vm.row_for_path ("/demo/features-odyssey-zeta");
        var agent = vm.row_for_path ("/demo/agent-root/features-odyssey/s1");
        var gone = vm.row_for_path ("/demo/features-odyssey-gone");

        assert (main.is_current && main.is_main && main.badge_text.has_prefix ("current"));
        assert (alpha.color == "orange" && alpha.branch_label == "develop" && alpha.folder == "features-odyssey-alpha");
        assert (agent.is_agent && "AGENT" in agent.badge_text);
        assert (zeta.is_locked && "locked" in zeta.badge_text);
        assert (gone.is_missing && "missing" in gone.badge_text);

        // Actions per row.
        assert (!main.can_switch && !main.can_remove && !main.can_lock && !main.can_move);
        assert (alpha.can_switch && alpha.can_remove && alpha.can_lock && !alpha.can_unlock && alpha.can_move);
        assert (zeta.can_switch && !zeta.can_remove && !zeta.can_lock && zeta.can_unlock && !zeta.can_move);
        assert (agent.can_remove && !agent.can_move);
        assert (!gone.can_switch && gone.can_remove && !gone.can_move);
        assert (vm.stale_count == 1);

        // The current linked worktree can be removed only while main can take the window.
        var cur_linked = new WorktreeSummary (alpha.summary.info, "orange", true, false);
        assert (new WorktreeRow (cur_linked, true).can_remove);
        assert (!new WorktreeRow (cur_linked, false).can_remove);

        // Counts arrive later: changed files become a badge without rebuilding the rows.
        int badge_signals = 0;
        vm.badges_changed.connect (() => { badge_signals++; });
        wt_vm_dirty (fake, "/demo/features-odyssey-alpha", 3);
        services.summary_cache.refresh_paths (new Gee.ArrayList<string>.wrap ({ "/demo/features-odyssey-alpha" }));
        pump_until (() => "3 ✎" in alpha.badge_text);
        assert ("3 ✎" in alpha.badge_text);
        assert (vm.row_for_path ("/demo/features-odyssey-alpha") == alpha);
        assert (badge_signals > 0);

        // The selection survives a reload by path.
        vm.selected = alpha;
        wt_vm_refresh (session);
        assert (vm.selected != null && vm.selected != alpha && vm.selected.path == "/demo/features-odyssey-alpha");

        // Lock, unlock, prune through the panel.
        OpOutcome? res = null;
        vm.lock_worktree.begin (vm.selected, "  travel  ", (o, r) => { res = vm.lock_worktree.end (r); });
        pump_until (() => res != null);
        assert (res.ok && vm.row_for_path ("/demo/features-odyssey-alpha").is_locked);
        res = null;
        vm.unlock_worktree.begin (vm.row_for_path ("/demo/features-odyssey-zeta"), (o, r) => { res = vm.unlock_worktree.end (r); });
        pump_until (() => res != null);
        assert (res.ok && !vm.row_for_path ("/demo/features-odyssey-zeta").is_locked);
        res = null;
        vm.prune.begin ((o, r) => { res = vm.prune.end (r); });
        pump_until (() => res != null);
        assert (res.ok && vm.stale_count == 0 && vm.row_for_path ("/demo/features-odyssey-gone") == null);
        vm.dispose_vm ();
        services.shutdown ();
    }

    private static string wt_tmp () {
        try {
            return GLib.DirUtils.make_tmp ("nogit-vm-wt-XXXXXX");
        } catch (GLib.Error e) {
            assert_not_reached ();
        }
    }

    private static void test_new_worktree_vm () {
        var services = demo_like_services ();
        var session = wt_vm_setup (services);
        var vm = new NewWorktreeViewModel (session);
        assert (vm.mode == WorktreeAddMode.NEW_BRANCH && vm.start_point == "HEAD");
        assert (vm.path == "" && !vm.can_create && vm.validation_message == "Enter a name for the new branch.");
        assert (WorktreeColors.is_valid (vm.color) && vm.color != "blue" && vm.color != "orange");
        assert (!vm.show_copy_files && !vm.has_submodules && !vm.init_submodules);
        assert (vm.after == WorktreeAfterCreate.SWITCH_HERE);

        // Preferences: the default "after creating" choice and one folder for all worktrees.
        var st = services.settings;
        st.worktree_after_create = WorktreeAfterCreateMode.STAY;
        st.worktree_location = WorktreeLocation.IN_FOLDER;
        st.worktree_root = "/srv/trees";
        var pref_vm = new NewWorktreeViewModel (session);
        assert (pref_vm.after == WorktreeAfterCreate.STAY);
        pref_vm.branch_name = "topic/x";
        assert (pref_vm.path == "/srv/trees/features-odyssey/topic-x");
        pref_vm.dispose_vm ();
        st.worktree_location = WorktreeLocation.NEXT_TO_REPO;
        st.worktree_name_pattern = "wt-{branch}";
        pref_vm = new NewWorktreeViewModel (session);
        pref_vm.branch_name = "topic/x";
        assert (pref_vm.path == "/demo/wt-topic-x");
        pref_vm.dispose_vm ();
        st.worktree_after_create = WorktreeAfterCreateMode.SWITCH_HERE;
        st.worktree_root = "";
        st.worktree_name_pattern = "{repo}-{branch}";

        // Repository Settings → Worktrees: a default color for new worktrees.
        OpOutcome? color_out = null;
        session.operations.set_config.begin (WorktreeService.DEFAULT_COLOR_KEY, "pink", (o, r) => {
            color_out = session.operations.set_config.end (r);
        });
        pump_until (() => color_out != null && session.config.get_string (WorktreeService.DEFAULT_COLOR_KEY) == "pink");
        pref_vm = new NewWorktreeViewModel (session);
        assert (pref_vm.color == "pink" && session.worktrees.next_color () == "pink");
        pref_vm.dispose_vm ();
        color_out = null;
        session.operations.set_config.begin (WorktreeService.DEFAULT_COLOR_KEY, null, (o, r) => {
            color_out = session.operations.set_config.end (r);
        });
        pump_until (() => color_out != null && session.config.get_string (WorktreeService.DEFAULT_COLOR_KEY) == null);
        assert (session.worktrees.next_color () == vm.color);

        // The folder follows the branch name.
        vm.branch_name = "topic/x";
        assert (vm.path == "/demo/features-odyssey-topic-x" && !vm.path_edited);
        assert (vm.can_create && vm.validation_message == "");
        assert (vm.command_preview == "git worktree add -b topic/x -- /demo/features-odyssey-topic-x");
        vm.branch_name = "develop";
        assert (!vm.can_create && vm.validation_message != "" && vm.command_preview == "");
        vm.branch_name = "bad..name";
        assert (!vm.can_create && vm.validation_message != "");

        // Once edited, the folder stays; Reset follows the name again.
        vm.branch_name = "topic/y";
        vm.path = "/demo/elsewhere";
        assert (vm.path_edited);
        vm.branch_name = "topic/z";
        assert (vm.path == "/demo/elsewhere" && vm.can_create);
        vm.follow_suggested_path ();
        assert (!vm.path_edited && vm.path == "/demo/features-odyssey-topic-z");

        // Folder checks: empty, relative, existing with files, existing and empty.
        vm.path = "";
        assert (vm.validation_message == "Choose a folder for the worktree." && !vm.can_create);
        vm.path = "relative/dir";
        assert (vm.validation_message == "Enter the full path of the folder.");
        string tmp = wt_tmp ();
        vm.path = tmp;
        assert (vm.can_create);
        try {
            GLib.FileUtils.set_contents (GLib.Path.build_filename (tmp, "f.txt"), "x");
        } catch (GLib.Error e) {
            assert_not_reached ();
        }
        vm.path = tmp + "/";
        vm.path = tmp;
        assert (!vm.can_create && "not an empty folder" in vm.validation_message);
        GLib.FileUtils.remove (GLib.Path.build_filename (tmp, "f.txt"));
        GLib.DirUtils.remove (tmp);
        vm.follow_suggested_path ();

        // Existing branches: the list marks branches open in a worktree.
        var head_name = session.head.branch;
        string? free_local = null;
        string? remote_new = null;
        foreach (var rf in session.refs) {
            if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name != head_name && rf.short_name != "develop"
                && session.worktrees.find_by_branch (rf.short_name) == null && free_local == null) {
                free_local = rf.short_name;
            }
        }
        for (uint i = 0; i < vm.branch_choices.get_n_items (); i++) {
            var ch = (WorktreeBranchChoice) vm.branch_choices.get_item (i);
            if (ch.is_remote && vm.choice_for (ch.local_name) == null && remote_new == null) {
                remote_new = ch.name;
            }
        }
        assert (free_local != null && remote_new != null);
        var dev_choice = vm.choice_for ("develop");
        assert (!dev_choice.selectable && dev_choice.reason == "Open in features-odyssey-alpha");
        assert (!vm.choice_for (head_name).selectable && vm.choice_for (head_name).reason == "Open in features-odyssey");
        assert (vm.choice_for (free_local).selectable);

        // Existing Branch starts on the first branch that is not open in a worktree.
        vm.mode = WorktreeAddMode.EXISTING_BRANCH;
        assert (vm.existing_branch == vm.first_selectable ().name && vm.choice_for (vm.existing_branch).selectable);
        assert (vm.can_create && vm.validation_message == "");
        vm.existing_branch = "";
        assert (vm.validation_message == "Choose a branch." && !vm.can_create);
        assert (vm.validation_target == "choice" && vm.validation_is_prompt);
        vm.existing_branch = "nope";
        assert (vm.validation_message == "There is no branch named “nope”.");
        vm.existing_branch = "develop";
        assert (!vm.can_create && "features-odyssey-alpha" in vm.validation_message);
        vm.existing_branch = free_local;
        string free_path = session.worktrees.suggest_path (free_local).get_path ();
        assert (vm.can_create && !vm.track_remote && vm.path == free_path);
        assert (vm.command_preview == "git worktree add -- %s %s".printf (free_path, free_local));
        vm.existing_branch = remote_new;
        var rch = vm.choice_for (remote_new);
        assert (vm.can_create && vm.track_remote);
        assert ("--track -b %s".printf (rch.local_name) in vm.command_preview && vm.command_preview.has_suffix (remote_new));
        vm.existing_branch = "origin/develop";
        assert (!vm.can_create && "already exists" in vm.validation_message);

        // Detached.
        vm.mode = WorktreeAddMode.DETACHED;
        assert (vm.validation_message == "Enter a commit, tag or branch.");
        vm.commitish = "v1.0";
        assert (vm.can_create && "--detach" in vm.command_preview && vm.path == "/demo/features-odyssey-v1.0");

        // Presets.
        var hex = session.head.oid.hex;
        var fc = NewWorktreeViewModel.for_commit (session, session.head.oid);
        assert (fc.mode == WorktreeAddMode.NEW_BRANCH && fc.start_point == hex && fc.commitish == hex);
        fc.branch_name = "from-commit";
        assert (fc.can_create && fc.command_preview.has_suffix (hex));
        var fr = NewWorktreeViewModel.for_remote (session, remote_new);
        assert (fr.mode == WorktreeAddMode.EXISTING_BRANCH && fr.track_remote && fr.can_create);
        var fb = NewWorktreeViewModel.for_branch (session, "develop");
        assert (fb.mode == WorktreeAddMode.EXISTING_BRANCH && !fb.can_create);

        // Copy-files option shows once the repository has patterns.
        OpOutcome? set_out = null;
        session.operations.set_config.begin (WorktreeService.COPY_FILES_KEY, ".env", (o, r) => { set_out = session.operations.set_config.end (r); });
        pump_until (() => set_out != null && session.worktrees.copy_patterns ().size == 1);
        var with_copy = new NewWorktreeViewModel (session);
        assert (with_copy.show_copy_files && with_copy.copy_files);

        // Create.
        fc.color = "pink";
        OpOutcome? created = null;
        fc.create.begin ((o, r) => { created = fc.create.end (r); });
        pump_until (() => created != null);
        assert (created.ok);
        var made = session.worktrees.find_by_branch ("from-commit");
        assert (made != null && made.color == "pink" && made.path == "/demo/features-odyssey-from-commit");
        // The folder stays the created one; the suggestion would now be "-2".
        assert (fc.path == "/demo/features-odyssey-from-commit");
        foreach (var v in new NewWorktreeViewModel[] { vm, fc, fr, fb, with_copy }) {
            v.dispose_vm ();
        }
        services.shutdown ();
    }

    private static void test_remove_worktree_vm () {
        var services = demo_like_services ();
        var fake = (FakeGitBackend) services.raw_backend;
        var session = open_demo_session (services);
        string p = "/demo/features-odyssey-rm";
        assert (wt_vm_add (session, new WorktreeAddRequest.new_branch (File.new_for_path (p), "rm-me")).ok);
        wt_vm_refresh (session);
        var target = session.worktrees.find_by_path (p);

        // Clean: plain Remove; no upstream, so no remote option.
        var clean = new RemoveWorktreeViewModel (session, target);
        bool done = false;
        clean.load.begin ((o, r) => { clean.load.end (r); done = true; });
        pump_until (() => done);
        assert (clean.loaded && clean.change_count == 0 && clean.primary_label == "Remove");
        assert (clean.delete_folder && clean.can_delete_branch && !clean.delete_branch);
        assert (clean.window_moves_to == "" && clean.upstream_label == "" && clean.window_note == "");
        assert (clean.changes_text == "" && clean.locked_note == "" && clean.can_remove);
        assert (clean.unpushed_text.has_suffix ("commits only on this branch (not on any remote)") || clean.unpushed_text.has_suffix ("commit only on this branch (not on any remote)"));
        assert (!clean.unpushed_ok);
        clean.delete_branch = true;
        assert (!clean.can_delete_remote_branch);
        // rm-me starts at HEAD, which is ahead of its upstream: those commits would be lost.
        int expected = -1;
        fake.count_unpushed.begin (session.info, "rm-me", null, (o, r) => {
            try { expected = fake.count_unpushed.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => expected >= 0);
        assert (expected > 0 && clean.unpushed_count == expected);
        assert (clean.branch_warning != "" && "rm-me" in clean.branch_warning);
        clean.delete_branch = false;
        assert (clean.branch_warning == "");

        // Dirty: the files, capped at 50, and the label says what is discarded.
        wt_vm_dirty (fake, p, 53);
        var dirty = new RemoveWorktreeViewModel (session, target);
        done = false;
        dirty.load.begin ((o, r) => { dirty.load.end (r); done = true; });
        pump_until (() => done);
        assert (dirty.change_count == 53 && dirty.files.get_n_items () == 50 && dirty.more_count == 3);
        assert (((RemoveWorktreeFile) dirty.files.get_item (0)).status == "?");
        assert (dirty.primary_label == "Discard 53 Changes and Remove");
        assert (dirty.changes_text == "53 uncommitted changes");

        // With an upstream the remote branch can go too, but only with the branch.
        OpOutcome? c1 = null;
        OpOutcome? c2 = null;
        session.operations.set_config.begin ("branch.rm-me.remote", "origin", (o, r) => { c1 = session.operations.set_config.end (r); });
        pump_until (() => c1 != null);
        session.operations.set_config.begin ("branch.rm-me.merge", "refs/heads/rm-me", (o, r) => { c2 = session.operations.set_config.end (r); });
        pump_until (() => c2 != null && session.config.get_string ("branch.rm-me.merge") != null);
        var up = new RemoveWorktreeViewModel (session, target);
        assert (up.upstream_label == "origin/rm-me" && !up.can_delete_remote_branch);
        up.delete_branch = true;
        assert (up.can_delete_remote_branch);
        up.delete_remote_branch = true;
        up.delete_branch = false;
        assert (!up.can_delete_remote_branch && !up.delete_remote_branch);

        // The window's own worktree: it moves to main first.
        var as_current = new WorktreeSummary (target.info, target.color, true, false);
        var cur = new RemoveWorktreeViewModel (session, as_current);
        assert (cur.window_moves_to == "/demo/features-odyssey");
        assert (cur.window_note == "This window shows this worktree, so it switches to features-odyssey (main) first.");
        // Main cannot be removed.
        var main_vm = new RemoveWorktreeViewModel (session, session.worktrees.main_worktree);
        assert (!main_vm.can_delete_branch && !main_vm.can_remove);
        OpOutcome? none = new OpOutcome (OpOutcomeKind.OK, "placeholder");
        main_vm.remove.begin (null, false, (o, r) => { none = main_vm.remove.end (r); done = true; });
        done = false;
        pump_until (() => done);
        assert (none == null);

        // D8: Stash them first, then nothing is discarded.
        var stashed = new RemoveWorktreeViewModel (session, target);
        done = false;
        stashed.load.begin ((o, r) => { stashed.load.end (r); done = true; });
        pump_until (() => done);
        int stashes_before = session.stashes != null ? session.stashes.size : 0;
        OpOutcome? st_out = null;
        stashed.stash_changes.begin ((o, r) => { st_out = stashed.stash_changes.end (r); });
        pump_until (() => st_out != null && stashed.change_count == 0);
        assert (st_out.ok && stashed.primary_label == "Remove" && stashed.changes_text == "");
        pump_until (() => session.stashes != null && session.stashes.size == stashes_before + 1);
        wt_vm_dirty (fake, p, 2);

        // Remove with the branch: git refuses an unmerged branch, so it stops there; force goes on.
        dirty.delete_branch = true;
        fake.fail_next (new GitError.NOT_FULLY_MERGED ("error: the branch 'rm-me' is not fully merged"), "delete_branch");
        OpOutcome? removed = null;
        dirty.remove.begin (null, false, (o, r) => { removed = dirty.remove.end (r); });
        pump_until (() => removed != null);
        assert (!removed.ok && removed.error is GitError.NOT_FULLY_MERGED);
        assert (dirty.needs_branch_force && dirty.stage == RemoveWorktreeStage.WORKTREE_REMOVED);
        assert (dirty.progress_message == "Removed worktree features-odyssey-rm. Branch rm-me is not fully merged, so it was not deleted.");
        foreach (var w in fake.primary_state.worktrees) {
            assert (w.path.get_path () != p);   // the worktree went before the branch step stopped
        }
        removed = null;
        dirty.remove.begin (null, true, (o, r) => { removed = dirty.remove.end (r); });
        pump_until (() => removed != null);
        assert (removed.ok && dirty.stage == RemoveWorktreeStage.DONE && !dirty.needs_branch_force);
        assert (dirty.progress_message == "Removed worktree features-odyssey-rm. Deleted branch rm-me.");
        assert (session.worktrees.find_by_path (p) == null);
        pump_until (() => session.refs != null && !refs_have (session, "refs/heads/rm-me"));
        assert (!refs_have (session, "refs/heads/rm-me"));

        // Locked: unlocked first; the label says so. Keep Branch after an unmerged stop finishes.
        string lp = "/demo/features-odyssey-locked";
        assert (wt_vm_add (session, new WorktreeAddRequest.new_branch (File.new_for_path (lp), "locked-b")).ok);
        OpOutcome? lk = null;
        session.operations.worktree_lock.begin (lp, "on a USB disk", (o, r) => { lk = session.operations.worktree_lock.end (r); });
        pump_until (() => lk != null);
        wt_vm_refresh (session);
        var locked_target = session.worktrees.find_by_path (lp);
        assert (locked_target != null && locked_target.is_locked);
        var locked = new RemoveWorktreeViewModel (session, locked_target);
        done = false;
        locked.load.begin ((o, r) => { locked.load.end (r); done = true; });
        pump_until (() => done);
        assert (locked.is_locked && locked.locked_note == "This worktree is locked: on a USB disk");
        assert (locked.primary_label == "Unlock and Remove");
        locked.delete_branch = true;
        fake.fail_next (new GitError.NOT_FULLY_MERGED ("error: the branch 'locked-b' is not fully merged"), "delete_branch");
        OpOutcome? lr = null;
        locked.remove.begin (null, false, (o, r) => { lr = locked.remove.end (r); });
        pump_until (() => lr != null);
        assert (locked.needs_branch_force);
        locked.keep_branch ();
        lr = null;
        locked.remove.begin (null, false, (o, r) => { lr = locked.remove.end (r); });
        pump_until (() => lr != null);
        assert (lr.ok && locked.stage == RemoveWorktreeStage.DONE);
        assert (locked.progress_message == "Removed worktree features-odyssey-locked.");
        assert (session.worktrees.find_by_path (lp) == null);
        assert (refs_have (session, "refs/heads/locked-b"));
        stashed.dispose_vm ();
        locked.dispose_vm ();
        foreach (var v in new RemoveWorktreeViewModel[] { clean, dirty, up, cur, main_vm }) {
            v.dispose_vm ();
        }
        services.shutdown ();
    }

    private static bool refs_have (RepositorySession session, string full) {
        foreach (var rf in session.refs) {
            if (rf.full_name == full) {
                return true;
            }
        }
        return false;
    }

    private static void test_branch_rows_worktree_markers_and_pills () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new BranchesPanelViewModel (session);
        assert (wt_vm_add (session, new WorktreeAddRequest.existing_branch (File.new_for_path ("/demo/features-odyssey-dev"), "develop"), "purple").ok);
        wt_vm_refresh (session);
        pump_until (() => ((BranchRow) vm.local_branches.get_item (1)).checked_out_in != "");
        var head = (BranchRow) vm.local_branches.get_item (0);
        var develop = (BranchRow) vm.local_branches.get_item (1);
        assert (develop.name == "develop" && develop.worktree_color == "purple" && develop.checked_out_in == "features-odyssey-dev");
        // The window's own branch is open in no other worktree.
        assert (head.is_head && head.checked_out_in == "");
        // The Worktrees group moved to its own panel.
        assert (vm.group_summaries.get_n_items () == 3);

        // Pills: a local branch open in another worktree carries its color.
        var colors = RefPills.worktree_colors_from (session.worktrees);
        assert (colors.get ("develop") == "purple" && !colors.has_key (session.head.branch));
        var pills = new RefPills ();
        pills.index (session.refs);
        pills.set_worktree_colors (colors);
        var dev_ref = develop.git_ref;
        string[] labels;
        string[] kinds;
        string[] targets;
        string[] pcolors;
        pills.pills_with_targets_for (dev_ref.peeled, out labels, out kinds, out targets, out pcolors);
        assert (labels.length == pcolors.length);
        bool saw = false;
        for (int i = 0; i < targets.length; i++) {
            if (targets[i] == "develop" && kinds[i] == "local") {
                assert (pcolors[i] == "purple");
                saw = true;
            } else {
                assert (pcolors[i] == "");
            }
        }
        assert (saw);

        // With two worktrees the window's own branch says "here", in this worktree's color.
        assert (head.worktree_here && head.worktree_color == "blue" && head.worktree_label == "here");
        assert (!develop.worktree_here && develop.worktree_label == "features-odyssey-dev");

        // Pills: this worktree's color on the HEAD pill too, and where each branch is open.
        assert (pills.apply_worktrees (session.worktrees));
        assert (!pills.apply_worktrees (session.worktrees));
        assert (pills.head_color == "blue" && pills.head_folder == "features-odyssey");
        assert (pills.worktree_tooltip ("local", "develop") == "Checked out in features-odyssey-dev");
        assert (pills.worktree_tooltip ("head", session.head.branch) == "Checked out here, in features-odyssey");
        assert (pills.worktree_tooltip ("local", "no-such-branch") == "");
        assert (pills.worktree_tooltip ("tag", "develop") == "");

        // The graph draws those colors and says where a branch is open.
        var graph = new GraphPanelViewModel (session, services.settings);
        pump_until (() => !graph.loading && graph.row_of_oid (dev_ref.peeled.hex) >= 0);
        int pill_changes = 0;
        graph.pills_changed.connect (() => { pill_changes++; });
        int dev_row = graph.row_of_oid (dev_ref.peeled.hex);
        string[] glabels;
        string[] gkinds;
        string[] gcolors;
        graph.pills_with_colors_at (dev_row, out glabels, out gkinds, out gcolors);
        int dev_pill = -1;
        for (int i = 0; i < glabels.length; i++) {
            if (gkinds[i] == "local" && gcolors[i] == "purple") {
                dev_pill = i;
            }
        }
        assert (dev_pill >= 0);
        assert (graph.pill_tooltip (dev_row, dev_pill) == "Checked out in features-odyssey-dev");
        int head_row = graph.row_of_oid (session.head.oid.hex);
        graph.pills_with_colors_at (head_row, out glabels, out gkinds, out gcolors);
        int head_pill = -1;
        for (int i = 0; i < gkinds.length; i++) {
            if (gkinds[i] == "head") {
                head_pill = i;
            } else if (gkinds[i] != "local") {
                assert (gcolors[i] == "");
                assert (graph.pill_tooltip (head_row, i) == null);
            }
        }
        assert (head_pill >= 0 && gcolors[head_pill] == "blue");
        assert (graph.pill_tooltip (head_row, head_pill) == "Checked out here, in features-odyssey");

        // The journal's pills carry the same colors.
        var journal = new JournalPanelViewModel (session);
        pump_until (() => !journal.loading && journal.rows.get_n_items () > 0);
        bool journal_head = false;
        for (uint i = 0; i < journal.rows.get_n_items (); i++) {
            var jr = (JournalRow) journal.rows.get_item (i);
            string[] jl;
            string[] jk;
            string[] jc;
            string[] pl;
            string[] pk;
            journal.pills_with_colors_for (jr, out jl, out jk, out jc);
            journal.pills_for (jr, out pl, out pk);
            assert (string.joinv ("|", jl) == string.joinv ("|", pl) && jc.length == jl.length);
            for (int k = 0; k < jk.length; k++) {
                if (jk[k] == "head") {
                    assert (jc[k] == "blue");
                    journal_head = true;
                }
            }
        }
        assert (journal_head);
        int journal_changes = 0;
        journal.pills_changed.connect (() => { journal_changes++; });

        // Removing the other worktree takes the marks away again.
        var other = session.worktrees.find_by_branch ("develop");
        OpOutcome? rm = null;
        session.operations.worktree_remove.begin (other.info.path.get_path (), false, (o, r) => { rm = session.operations.worktree_remove.end (r); });
        pump_until (() => rm != null);
        assert (rm.ok);
        wt_vm_refresh (session);
        pump_until (() => pill_changes > 0 && journal_changes > 0 && !head.worktree_here);
        journal.dispose_vm ();
        assert (develop.worktree_color == "" && develop.checked_out_in == "" && head.worktree_color == "");
        graph.pills_with_colors_at (head_row, out glabels, out gkinds, out gcolors);
        foreach (unowned string c in gcolors) {
            assert (c == "");
        }
        graph.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();
    }

    private static BranchRow make_branch_row (string name, uint i, bool head = false) {
        var oid = Oid ("0123456789abcdef0123456789abcdef01234567");
        return new BranchRow (new Ref ("refs/heads/" + name, name, RefKind.LOCAL_BRANCH, oid, oid, head), i, (int) i);
    }

    private static Ref make_ref (string full, RefKind kind, string? remote = null, string? symref = null) {
        var oid = Oid ("0123456789abcdef0123456789abcdef01234567");
        string short_name = full.substring (full.index_of_char ('/', 5) + 1);
        return new Ref (full, short_name, kind, oid, oid, false, symref, null, remote);
    }

    private static void test_graph_ref_filter () {
        var main = make_ref ("refs/heads/main", RefKind.LOCAL_BRANCH);
        var dev = make_ref ("refs/heads/dev", RefKind.LOCAL_BRANCH);
        var o_main = make_ref ("refs/remotes/origin/main", RefKind.REMOTE_BRANCH, "origin");
        var o_head = make_ref ("refs/remotes/origin/HEAD", RefKind.REMOTE_BRANCH, "origin", "refs/remotes/origin/main");
        var u_main = make_ref ("refs/remotes/upstream/main", RefKind.REMOTE_BRANCH, "upstream");
        var v1 = make_ref ("refs/tags/v1", RefKind.TAG);
        var v2 = make_ref ("refs/tags/v2", RefKind.TAG);
        var refs = new Gee.ArrayList<Ref> ();
        refs.add_all_array ({ main, dev, o_main, o_head, u_main, v1, v2 });
        var st0 = new StashEntry (0, Oid ("1111111111111111111111111111111111111111"), "wip", new GLib.DateTime.now_utc ());
        var st1 = new StashEntry (1, Oid ("2222222222222222222222222222222222222222"), "old", new GLib.DateTime.now_utc ());
        var stashes = new Gee.ArrayList<StashEntry> ();
        stashes.add_all_array ({ st0, st1 });

        var f = new GraphRefFilter ();
        int changes = 0;
        f.changed.connect (() => { changes++; });

        // Defaults: HEAD, locals and remotes whole; tags and stashes off.
        var sel = f.selection_for (refs, stashes);
        assert (sel != null && sel.head && sel.branches && !sel.tags);
        assert (sel.remotes.size == 2 && sel.remotes.contains ("origin") && sel.remotes.contains ("upstream"));
        assert (sel.tips.size == 0);
        assert (!f.is_visible (v1) && f.is_visible (dev) && !f.is_stash_visible (st0));

        // One hidden local: locals are listed one by one; tri-state counts follow.
        f.set_ref_visible (dev, false);
        assert (changes == 1);
        f.set_ref_visible (dev, false);
        assert (changes == 1);
        sel = f.selection_for (refs, stashes);
        assert (!sel.branches && sel.tips.size == 1 && sel.tips.get (0) == "refs/heads/main");
        assert (f.visible_count (GraphRefFilter.LOCAL, 2) == 1);

        // One tag and one stash on: listed, the stash by commit id.
        f.set_ref_visible (v2, true);
        f.set_stash_visible (st1, true);
        sel = f.selection_for (refs, stashes);
        assert (sel.tips.contains ("refs/tags/v2") && !sel.tips.contains ("refs/tags/v1"));
        assert (sel.tips.contains (st1.oid.hex) && !sel.tips.contains (st0.oid.hex));
        assert (f.visible_count (GraphRefFilter.TAG, 2) == 1);

        // A remote off: its branches leave; the other remote stays whole.
        changes = 0;
        f.set_category_visible (GraphRefFilter.remote_category ("upstream"), false);
        assert (changes == 1);
        sel = f.selection_for (refs, stashes);
        assert (sel.remotes.size == 1 && sel.remotes.get (0) == "origin");
        assert (!sel.tips.contains ("refs/remotes/upstream/main"));

        // A whole category on drops its exceptions, in one change.
        changes = 0;
        f.set_category_visible (GraphRefFilter.TAG, true);
        assert (changes == 1 && f.exception_count (GraphRefFilter.TAG) == 0);
        assert (f.selection_for (refs, stashes).tags);

        // Batches emit once; prune drops refs and stashes that are gone, each kind on its own.
        changes = 0;
        f.begin_batch ();
        f.set_ref_visible (main, false);
        f.set_ref_visible (o_main, false);
        f.end_batch ();
        assert (changes == 1);
        var live = new Gee.HashSet<string> ();
        live.add ("refs/heads/main");
        f.prune (live, false);
        assert (f.exception_map ().has_key ("refs/heads/main") && !f.exception_map ().has_key ("refs/heads/dev"));
        assert (f.exception_map ().has_key (GraphRefFilter.stash_key (st1)));
        f.prune (new Gee.HashSet<string> (), true);
        assert (!f.exception_map ().has_key (GraphRefFilter.stash_key (st1)));

        // HEAD walked through its branch even with the HEAD box off.
        var on_dev = new HeadInfo ("dev", main.target, false, false);
        f.head_visible = false;
        assert (f.walks_head (on_dev));
        f.set_ref_visible (dev, false);
        assert (!f.walks_head (on_dev));

        // Show only: just those refs, nothing else, HEAD off.
        var only = new Gee.ArrayList<Ref> ();
        only.add (v1);
        f.show_only (only);
        sel = f.selection_for (refs, stashes);
        assert (!sel.head && !sel.branches && !sel.tags && sel.remotes.size == 0);
        assert (sel.tips.size == 1 && sel.tips.get (0) == "refs/tags/v1");

        // Nothing changed from git's usual walk: no selection at all.
        var usual = new GraphRefFilter ();
        usual.tags_default = true;
        assert (usual.selection_for (refs, stashes) == null);
    }

    /* The check boxes are saved per repository and shared by every window of it. */
    private static void test_graph_filter_store () {
        string dir;
        try {
            dir = GLib.DirUtils.make_tmp ("nogit-gfs-XXXXXX");
        } catch (GLib.Error e) {
            assert_not_reached ();
        }
        var store = new GraphFilterStore (dir, false, 10);
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var a = new BranchesPanelViewModel (session, store);
        var b = new BranchesPanelViewModel (session, store);
        string key = GraphFilterStore.key_for (session.info);
        assert (key != "" && store.load (key) == null);

        // A change in one window is saved and shown in the other window at once.
        var develop = (BranchRow) a.local_branches.get_item (1);
        develop.visible_in_graph = false;
        a.graph_filter.set_category_visible (GraphRefFilter.TAG, true);
        a.graph_filter.recyclable_visible = true;
        assert (!((BranchRow) b.local_branches.get_item (1)).visible_in_graph);
        assert (b.graph_filter.tags_default && b.graph_filter.recyclable_visible);

        // Written to disk after the delay; a fresh store (next start) reads the same state.
        store.flush ();
        assert (GLib.FileUtils.test (store.path_for (key), GLib.FileTest.EXISTS));
        var store2 = new GraphFilterStore (dir, false, 10);
        var c = new BranchesPanelViewModel (session, store2);
        assert (c.graph_filter.tags_default && c.graph_filter.recyclable_visible && c.graph_filter.head_visible);
        assert (!((BranchRow) c.local_branches.get_item (1)).visible_in_graph);
        assert (((BranchRow) c.local_branches.get_item (0)).visible_in_graph);

        // A corrupt file is set aside: the defaults apply.
        try {
            GLib.FileUtils.set_contents (store.path_for (key), "{ not json");
        } catch (GLib.Error e) {
            assert_not_reached ();
        }
        var store3 = new GraphFilterStore (dir, false, 10);
        assert (store3.load (key) == null);
        var d = new BranchesPanelViewModel (session, store3);
        assert (!d.graph_filter.tags_default && d.graph_filter.exception_map ().size == 0);

        // A view model without a store keeps its boxes to itself.
        var lone = new BranchesPanelViewModel (session);
        assert (((BranchRow) lone.local_branches.get_item (1)).visible_in_graph);

        // JSON round trip keeps stashes by commit id and remote defaults.
        var f = new GraphRefFilter ();
        f.set_category_visible (GraphRefFilter.remote_category ("origin"), false);
        f.set_stash_visible ((StashEntry) ((StashRow) a.stashes.get_item (1)).entry, true);
        var g = new GraphRefFilter ();
        g.apply_json (f.to_json ());
        assert (!g.category_default (GraphRefFilter.remote_category ("origin")));
        assert (g.is_stash_visible (((StashRow) a.stashes.get_item (1)).entry));
        assert (!g.is_stash_visible (((StashRow) a.stashes.get_item (0)).entry));

        foreach (var vm in new BranchesPanelViewModel[] { a, b, c, d, lone }) {
            vm.dispose_vm ();
        }
        services.shutdown ();
        try {
            var en = GLib.File.new_for_path (store.dir).enumerate_children ("standard::name", 0);
            GLib.FileInfo? info;
            while ((info = en.next_file ()) != null) {
                GLib.FileUtils.unlink (GLib.Path.build_filename (store.dir, info.get_name ()));
            }
        } catch (GLib.Error e) {
        }
        GLib.DirUtils.remove (store.dir);
        GLib.DirUtils.remove (dir);
    }

    private static string tree_outline (GLib.ListModel items, string indent = "") {
        var sb = new GLib.StringBuilder ();
        for (uint i = 0; i < items.get_n_items (); i++) {
            var item = items.get_item (i);
            var folder = item as BranchFolderRow;
            if (folder != null) {
                sb.append_printf ("%s%s/ (%d)\n", indent, folder.label, folder.branch_count);
                sb.append (tree_outline (folder.children, indent + "  "));
            } else if (item is BranchRow) {
                sb.append_printf ("%s%s\n", indent, ((BranchRow) item).tree_display_name);
            } else if (item is BranchGroupRow) {
                var grp = (BranchGroupRow) item;
                sb.append_printf ("%s[%s]\n", indent, grp.label);
                if (grp.children != null) {
                    sb.append (tree_outline (grp.children, indent + "  "));
                }
            } else if (item is StashRow) {
                sb.append_printf ("%s%s\n", indent, ((StashRow) item).label);
            }
        }
        return sb.str;
    }

    /* Slash-separated names become folders: folders first (by name, case-insensitive), then branches in the given order. */
    private static void test_branch_tree_folders () {
        var rows = new Gee.ArrayList<BranchRow> ();
        string[] names = { "main", "bugfix/login", "Task/OPL-1", "bugfix/ui/crash", "task/OPL-2", "bugfix/alpha", "develop" };
        for (int i = 0; i < names.length; i++) {
            rows.add (make_branch_row (names[i], i, names[i] == "bugfix/login"));
        }
        int matched;
        var store = new GLib.ListStore (typeof (GLib.Object));
        store.splice (0, 0, BranchTreeViewModel.build_tree (rows, "local:", "", "", out matched));
        assert (matched == 7);
        assert_cmpstr (tree_outline (store), GLib.CompareOperator.EQ,
            "bugfix/ (3)\n" +
            "  ui/ (1)\n" +
            "    crash\n" +
            "  ▶ login\n" +
            "  alpha\n" +
            "Task/ (1)\n" +
            "  OPL-1\n" +
            "task/ (1)\n" +
            "  OPL-2\n" +
            "main\n" +
            "develop\n");
        var bugfix = (BranchFolderRow) store.get_item (0);
        assert (bugfix.key == "local:bugfix");
        assert (((BranchFolderRow) bugfix.children.get_item (0)).key == "local:bugfix/ui");
        var all = new Gee.ArrayList<BranchRow> ();
        bugfix.collect_branches (all);
        assert (all.size == 3);

        // A filter keeps matching branches and the folders on their way, matched case-insensitively.
        store.remove_all ();
        store.splice (0, 0, BranchTreeViewModel.build_tree (rows, "local:", "", "opl", out matched));
        assert (matched == 2);
        assert_cmpstr (tree_outline (store), GLib.CompareOperator.EQ, "Task/ (1)\n  OPL-1\ntask/ (1)\n  OPL-2\n");
        // The folder name matches too: "bugfix/" finds everything inside it.
        store.remove_all ();
        store.splice (0, 0, BranchTreeViewModel.build_tree (rows, "local:", "", "bugfix/u", out matched));
        assert_cmpstr (tree_outline (store), GLib.CompareOperator.EQ, "bugfix/ (1)\n  ui/ (1)\n    crash\n");

        // Remote branches drop the remote's own prefix before splitting.
        var oid = Oid ("0123456789abcdef0123456789abcdef01234567");
        var remote_rows = new Gee.ArrayList<BranchRow> ();
        remote_rows.add (new BranchRow (new Ref ("refs/remotes/origin/bugfix/x", "origin/bugfix/x",
                                                 RefKind.REMOTE_BRANCH, oid, oid, false), 0, 0));
        remote_rows.add (new BranchRow (new Ref ("refs/remotes/origin/main", "origin/main",
                                                 RefKind.REMOTE_BRANCH, oid, oid, false), 1, 1));
        store.remove_all ();
        store.splice (0, 0, BranchTreeViewModel.build_tree (remote_rows, "remote:origin:", "origin/", "", out matched));
        assert_cmpstr (tree_outline (store), GLib.CompareOperator.EQ, "bugfix/ (1)\n  x\nmain\n");
        assert (((BranchFolderRow) store.get_item (0)).key == "remote:origin:bugfix");
    }

    /* A list's tree over the demo branches: head folder opened, groups kept, filter, expansion memory, folder graph toggles. */
    /* A list's tree over the demo branches: categories, head folder opened, filter, expansion memory, graph boxes. */
    private static void test_branch_tree_view_model () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new BranchesPanelViewModel (session);
        var tree = new BranchTreeViewModel (vm, true, true);
        var no_graph = new BranchTreeViewModel (vm, true, false);
        var plain = new BranchTreeViewModel (vm, false);
        // HEAD, Local Branches, origin, Tags, Stashes, Recyclable Commits; without a graph, no HEAD / Recyclable.
        assert (tree.root.get_n_items () == 6 && no_graph.root.get_n_items () == 4 && plain.root.get_n_items () == 4);
        assert (tree.has_expandable_roots && tree.match_count == 16);
        var head = (BranchGroupRow) tree.root.get_item (0);
        assert (head.kind == BranchGroupKind.HEAD && head.children == null && head.subtitle == vm.head_short_id);
        assert (head.subtitle.length == 8 && head.label == "HEAD");
        var local = (BranchGroupRow) tree.root.get_item (1);
        assert (local.kind == BranchGroupKind.LOCAL && local.label == "Local Branches (4)");
        // Locals: docs/, feature/ (head), release/, develop.
        var feature = (BranchFolderRow) local.children.get_item (1);
        assert (((BranchFolderRow) local.children.get_item (0)).label == "docs" && feature.label == "feature");
        assert (((BranchRow) local.children.get_item (3)).name == "develop");
        // Local Branches and the checked-out branch's folder start open; other categories start closed.
        assert (tree.is_expanded (local.key) && tree.is_expanded ("local:feature") && !tree.is_expanded ("local:docs"));
        var origin = (BranchGroupRow) tree.root.get_item (2);
        assert (origin.label == "origin (5)" && !tree.is_expanded (origin.key));
        assert (origin.subtitle == vm.remote_url ("origin"));
        assert (((BranchGroupRow) tree.root.get_item (3)).label == "Tags (5)");
        assert (((BranchGroupRow) tree.root.get_item (4)).label == "Stashes (2)");
        var recyclable = (BranchGroupRow) tree.root.get_item (5);
        assert (recyclable.kind == BranchGroupKind.RECYCLABLE && recyclable.label == "Recyclable Commits");
        // A remote's branches are folders too, without the "origin/" prefix.
        bool remote_has_folder = false;
        for (uint i = 0; i < origin.children.get_n_items (); i++) {
            var f = origin.children.get_item (i) as BranchFolderRow;
            if (f != null) {
                assert (f.key.has_prefix ("remote:origin:") && !f.label.has_prefix ("origin"));
                remote_has_folder = true;
            }
        }
        assert (remote_has_folder);

        // The user's expansion survives a rebuild of the rows.
        tree.set_expanded ("local:docs", true);
        tree.set_expanded ("local:feature", false);
        tree.set_expanded (origin.key, true);
        vm.lists_rebuilt ();
        assert (tree.is_expanded ("local:docs") && !tree.is_expanded ("local:feature") && tree.is_expanded ("group:origin"));

        // Filtering: only matches, every folder open, empty categories gone (HEAD / Recyclable stay);
        // one list's filter leaves the other lists alone.
        int rebuilds = 0;
        tree.rebuilt.connect (() => { rebuilds++; });
        tree.filter_text = "  THERMAL ";
        assert (rebuilds == 1 && tree.filter_active && tree.match_count == 2);
        assert (plain.root.get_n_items () == 4 && no_graph.root.get_n_items () == 4);
        assert_cmpstr (tree_outline (tree.root), GLib.CompareOperator.EQ,
            "[HEAD]\n[Local Branches (1)]\n  docs/ (1)\n    thermal-readiness\n" +
            "[origin (1)]\n  docs/ (1)\n    thermal-readiness\n[Recyclable Commits]\n");
        assert (tree.is_expanded ("local:feature") && tree.is_expanded ("group:__tags__"));
        // Closing a folder while filtering lasts until the filter changes, and does not touch the saved state.
        tree.set_expanded ("local:docs", false);
        assert (!tree.is_expanded ("local:docs"));
        tree.filter_text = "thermal-";
        assert (tree.is_expanded ("local:docs"));
        tree.filter_text = "no-such-branch";
        assert (tree.root.get_n_items () == 2 && tree.match_count == 0);
        // Stashes match on their message too.
        tree.filter_text = "stash@{1}";
        assert (tree.match_count == 1);
        tree.filter_text = "";
        assert (tree.root.get_n_items () == 6);
        assert (tree.is_expanded ("local:docs") && !tree.is_expanded ("local:feature"));

        // Category boxes: locals and remotes on, tags and stashes off by default; HEAD on, Recyclable off.
        local = (BranchGroupRow) tree.root.get_item (1);
        var tags = (BranchGroupRow) tree.root.get_item (3);
        var stashes = (BranchGroupRow) tree.root.get_item (4);
        recyclable = (BranchGroupRow) tree.root.get_item (5);
        assert (((BranchGroupRow) tree.root.get_item (0)).all_visible);
        assert (local.all_visible && !local.mixed_visible && !tags.all_visible && !tags.mixed_visible);
        assert (!stashes.all_visible && !recyclable.all_visible);

        // A folder's box shows or hides all its branches, with one graph redraw; the category turns mixed.
        var plain_docs = (BranchFolderRow) plain.root.get_item (0);
        assert (plain_docs.all_visible && !plain_docs.mixed_visible);
        int redraws = 0;
        vm.graph_visibility_changed.connect (() => { redraws++; });
        plain.set_folder_visible_in_graph (plain_docs, false);
        assert (redraws == 1 && !plain_docs.all_visible && !plain_docs.mixed_visible);
        assert (vm.graph_filter.exception_map ().has_key ("refs/heads/docs/thermal-readiness"));
        assert (!local.all_visible && local.mixed_visible);
        plain.set_folder_visible_in_graph (plain_docs, false);
        assert (redraws == 1);
        plain.set_folder_visible_in_graph (plain_docs, true);
        assert (redraws == 2 && plain_docs.all_visible && vm.graph_filter.exception_count (GraphRefFilter.LOCAL) == 0);
        assert (local.all_visible && !local.mixed_visible);

        // A category's box covers the whole category and every row in it, with one redraw.
        tree.set_group_visible_in_graph (tags, true);
        assert (redraws == 3 && tags.all_visible && vm.graph_filter.tags_default);
        for (uint i = 0; i < vm.tags.get_n_items (); i++) {
            assert (((BranchRow) vm.tags.get_item (i)).visible_in_graph);
        }
        ((BranchRow) vm.tags.get_item (0)).visible_in_graph = false;
        assert (redraws == 4 && tags.mixed_visible && !tags.all_visible);
        tree.set_group_visible_in_graph (stashes, true);
        assert (stashes.all_visible && ((StashRow) vm.stashes.get_item (0)).visible_in_graph);
        // HEAD and Recyclable Commits switch the filter's own flags.
        tree.set_group_visible_in_graph (recyclable, true);
        assert (vm.graph_filter.recyclable_visible && recyclable.all_visible);
        tree.set_group_visible_in_graph ((BranchGroupRow) tree.root.get_item (0), false);
        assert (!vm.graph_filter.head_visible && !((BranchGroupRow) tree.root.get_item (0)).all_visible);
        tree = null;
        no_graph = null;
        plain = null;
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

    private static bool tree_reaches_node (GLib.ListModel model, string node_key) {
        for (uint i = 0; i < model.get_n_items (); i++) {
            var row = model.get_item (i) as RepoTreeRow;
            if (row == null || row.is_placeholder) {
                continue;
            }
            if (row.node_key == node_key) {
                return true;
            }
            if (row.expanded && tree_reaches_node (row.children, node_key)) {
                return true;
            }
        }
        return false;
    }

    private static string repo_child_names (RepoTreeRow row) {
        var sb = new StringBuilder ();
        for (uint i = 0; i < row.children.get_n_items (); i++) {
            var ch = (RepoTreeRow) row.children.get_item (i);
            if (sb.len > 0) {
                sb.append_c (',');
            }
            sb.append (ch.kind == RepoTreeRowKind.NEW_WORKTREE ? "+" : ch.name);
        }
        return sb.str;
    }

    /* Worktrees nest under their repository; linked entries fold; activation; the grouping toggle. */
    private static void test_repositories_panel_worktrees () {
        var services = demo_like_services ();
        var session = wt_vm_setup (services);
        string main_path = session.info.work_tree.get_path ();
        var vm = new RepositoriesPanelViewModel (services, session);
        assert (vm.group_by_worktree && services.settings.repos_group_by_worktree);

        var home = vm.home_row ();
        assert (home != null && home.is_current && home.current_elsewhere && !home.shows_current);
        assert (home.worktree_count == 5);
        // Main first, then by folder name, missing last; "New worktree…" closes the list.
        assert (repo_child_names (home) == "features-odyssey,features-odyssey-alpha,features-odyssey-zeta,s1,features-odyssey-gone,+");
        var main_wt = vm.find_worktree_row (main_path);
        assert (main_wt != null && main_wt.is_current && main_wt.shows_current && main_wt.is_own_worktree);
        assert (main_wt.label == "feature/2284-keyboard-command-shortcuts");
        assert (main_wt.accessible_description.has_prefix ("Current worktree"));
        var alpha = vm.find_worktree_row ("/demo/features-odyssey-alpha");
        assert (alpha != null && !alpha.is_current && alpha.label == "develop");
        assert (alpha.worktree != null && alpha.worktree.color == "orange");
        var zeta = vm.find_worktree_row ("/demo/features-odyssey-zeta");
        assert (zeta.worktree.is_locked && wt_badges (zeta) == "locked");
        var agent = vm.find_worktree_row ("/demo/agent-root/features-odyssey/s1");
        assert (agent.worktree.is_agent && wt_badges (agent) == "AGENT");
        var gone = vm.find_worktree_row ("/demo/features-odyssey-gone");
        assert (gone.missing && wt_badges (gone) == "missing");
        // Worktree rows don't move between groups and take no drops.
        assert (!vm.can_move_row (alpha, null));
        bool valid;
        vm.resolve_drop_group_id (alpha, out valid);
        assert (!valid);

        // Activation: a worktree switches this window or opens a new one; the current one and
        // missing ones do nothing; "New worktree…" asks for the dialog.
        string? switched = null;
        string? opened = null;
        int new_wt = 0;
        vm.switch_requested.connect ((p) => { switched = p; });
        vm.open_in_new_window_requested.connect ((p) => { opened = p; });
        vm.new_worktree_requested.connect (() => { new_wt++; });
        vm.activate_row (main_wt);
        vm.activate_row (main_wt, RepoOpenMode.NEW_WINDOW);
        vm.activate_row (gone);
        vm.activate_row (home);
        assert (switched == null && opened == null);
        vm.activate_row (alpha);
        assert (switched == "/demo/features-odyssey-alpha");
        vm.activate_row (alpha, RepoOpenMode.NEW_WINDOW);
        assert (opened == "/demo/features-odyssey-alpha");
        vm.activate_row ((RepoTreeRow) home.children.get_item (home.children.get_n_items () - 1));
        assert (new_wt == 1);

        // Counts follow the worktree list in place: same row objects.
        var alpha_state = wt_vm_state ((FakeGitBackend) services.raw_backend, "/demo/features-odyssey-alpha");
        assert (alpha_state != null);
        alpha.worktree.summary.dirty_count = 3;
        session.worktrees.changed ();
        assert (vm.find_worktree_row ("/demo/features-odyssey-alpha") == alpha);

        // An entry for a linked worktree (older builds listed them) folds into its repository.
        services.registry.add ("/demo/features-odyssey-alpha");
        assert (vm.find_row ("repo:%s".printf (PathUtil.canonical_path ("/demo/features-odyssey-alpha"))) == null);
        assert (vm.find_worktree_row ("/demo/features-odyssey-alpha") != null);

        // Grouping off: no worktree rows, the linked entry is an ordinary row, the setting follows.
        vm.group_by_worktree = false;
        assert (!services.settings.repos_group_by_worktree);
        home = vm.home_row ();
        assert (home.worktree_count == 0 && !home.current_elsewhere && home.shows_current);
        assert (vm.find_worktree_row (main_path) == null);
        assert (vm.find_row ("repo:%s".printf (PathUtil.canonical_path ("/demo/features-odyssey-alpha"))) != null);
        services.settings.repos_group_by_worktree = true;
        assert (vm.group_by_worktree && vm.find_worktree_row (main_path) != null);
        services.registry.remove ("/demo/features-odyssey-alpha");

        // A window on a linked worktree: its repository's row stands for the main worktree.
        RepositorySession? linked = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey-alpha"), null, (o, r) => {
            try {
                linked = services.open_repository.end (r);
            } catch (Error e) {
                error ("%s", e.message);
            }
        });
        pump_until (() => linked != null);
        assert (linked.info.main_worktree_root == main_path);
        // Not listed on its own.
        assert (services.registry.find_by_path ("/demo/features-odyssey-alpha") == null);
        // The panel starts the worktree list; the rows arrive with it.
        var lvm = new RepositoriesPanelViewModel (services, linked);
        pump_until (() => linked.worktrees.loaded && lvm.home_row () != null && lvm.home_row ().worktree_count > 0);
        var lhome = lvm.home_row ();
        assert (lhome != null && lhome.is_current && lhome.path == main_path);
        assert (lhome.current_elsewhere && !lvm.shows_here (lhome));
        var lalpha = lvm.find_worktree_row ("/demo/features-odyssey-alpha");
        assert (lalpha != null && lalpha.shows_current);
        var lmain = lvm.find_worktree_row (main_path);
        assert (lmain != null && !lmain.is_current);
        string? lswitched = null;
        lvm.switch_requested.connect ((p) => { lswitched = p; });
        lvm.activate_row (lalpha);
        assert (lswitched == null);
        lvm.activate_row (lhome);        // the main worktree
        assert (lswitched == main_path);
        // Ungrouped, the repository row is this window's again.
        lvm.group_by_worktree = false;
        assert (lvm.home_row ().shows_current);
        lvm.group_by_worktree = true;

        lvm.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();
    }

    private static string wt_badges (RepoTreeRow row) {
        var sb = new StringBuilder ();
        foreach (var b in row.worktree_badges) {
            if (sb.len > 0) {
                sb.append_c (' ');
            }
            sb.append (b.text);
        }
        return sb.str;
    }

    private static void test_repositories_panel_move_and_drag () {
        var services = demo_like_services ();
        ((FakeGitBackend) services.raw_backend).primary_state.seed_demo_submodules ();
        var session = open_demo_session (services);
        var vm = new RepositoriesPanelViewModel (services, session);
        var vm2 = new RepositoriesPanelViewModel (services, session);

        var g_work = services.registry.create_group ("Work");
        var g_sub = services.registry.create_group ("Frontend", null, g_work.id);
        var g_other = services.registry.create_group ("Other");

        // Collapse Work and Frontend so we verify move_row expands the full ancestor chain.
        var r_work = vm.find_row ("grp:%s".printf (g_work.id));
        var r_sub = vm.find_row ("grp:%s".printf (g_sub.id));
        assert (r_work != null && r_sub != null);
        vm.set_row_expanded (r_sub, false);
        vm.set_row_expanded (r_work, false);
        assert (!g_work.expanded && !g_sub.expanded);

        // active_drag_row and null-safety.
        assert (vm.active_drag_row () == null);
        assert (!vm.can_move_row (null, g_work.id));

        var r_ground = vm.find_row ("repo:/demo/ground-control-ui");
        var r_odyssey = vm.find_row ("repo:/demo/odyssey");
        var r_submod = vm.find_submodule_row ("libs/core");
        var r_placeholder = RepoTreeRow.new_placeholder ("x");
        assert (r_ground != null && r_odyssey != null && r_submod != null);

        // resolve_drop_group_id for group, grouped repo, top-level repo, empty area, submodule, placeholder.
        bool valid = false;
        assert (vm.resolve_drop_group_id (r_work, out valid) == g_work.id && valid);
        assert (vm.resolve_drop_group_id (r_odyssey, out valid) == r_odyssey.group_id && valid);
        assert (vm.resolve_drop_group_id (r_ground, out valid) == null && valid);
        assert (vm.resolve_drop_group_id (null, out valid) == null && valid);
        assert (vm.resolve_drop_group_id (r_submod, out valid) == null && !valid);
        assert (vm.resolve_drop_group_id (r_placeholder, out valid) == null && !valid);

        // can_move_row validations & cycle rejection.
        assert (!vm.can_move_row (r_submod, g_work.id));
        assert (!vm.can_move_row (r_placeholder, g_work.id));
        assert (!vm.can_move_row (r_ground, null));
        assert (vm.can_move_row (r_ground, g_sub.id));
        assert (!vm.can_move_row (r_work, g_work.id));
        assert (!vm.can_move_row (r_work, g_sub.id));
        assert (vm.can_move_row (r_sub, g_other.id));

        // move_row expands collapsed nested destination & its collapsed parent, and syncs second VM.
        assert (vm.move_row (r_ground, g_sub.id));
        assert (g_work.expanded && g_sub.expanded);
        assert (tree_reaches_node (vm.root_items, "repo:/demo/ground-control-ui"));
        assert (vm2.find_row ("repo:/demo/ground-control-ui").group_id == g_sub.id);

        // Filter text preserved across moves.
        vm.filter_text = "ground";
        assert (vm.root_items.get_n_items () == 1);
        assert (vm.move_row (vm.find_row ("repo:/demo/ground-control-ui"), null));
        assert (vm.root_items.get_n_items () == 1);
        assert (((RepoTreeRow) vm.root_items.get_item (0)).node_key == "repo:/demo/ground-control-ui");
        vm.filter_text = "";

        // Move group under Other and back to Top Level.
        assert (!vm.move_row (vm.find_row ("grp:%s".printf (g_work.id)), g_sub.id));
        assert (vm.move_row (vm.find_row ("grp:%s".printf (g_work.id)), g_other.id));
        assert (services.registry.find_group (g_work.id).parent_id == g_other.id);
        assert (vm.move_row (vm.find_row ("grp:%s".printf (g_work.id)), null));
        assert (services.registry.find_group (g_work.id).parent_id == null);

        // set_row_expanded during active drag updates window state only (not grp.expanded / expansion_state_changed).
        int exp_signals = 0;
        vm.expansion_state_changed.connect (() => { exp_signals++; });
        r_work = vm.find_row ("grp:%s".printf (g_work.id));
        vm.active_drag_node_key = "repo:/demo/ground-control-ui";
        assert (vm.active_drag_row () != null);
        vm.set_row_expanded (r_work, false);
        assert (!r_work.expanded);
        assert (g_work.expanded);
        assert (exp_signals == 0);
        vm.active_drag_node_key = null;

        // A group opened only by hovering during a drag closes again when the drag ends, and nothing is saved.
        var r_other = vm.find_row ("grp:%s".printf (g_other.id));
        assert (r_other != null);
        vm.set_row_expanded (r_other, false);
        exp_signals = 0;
        vm.active_drag_node_key = "repo:/demo/ground-control-ui";
        vm.set_row_expanded (r_other, true);
        assert (r_other.expanded && vm.expanded_keys.contains ("grp:%s".printf (g_other.id)));
        assert (!g_other.expanded);
        assert (exp_signals == 0);
        vm.active_drag_node_key = null;
        assert (!r_other.expanded);
        assert (!vm.expanded_keys.contains ("grp:%s".printf (g_other.id)));
        assert (exp_signals == 0);

        // move_targets_for returns hierarchical labels in depth-first order and excludes invalid targets.
        var g_targets = vm.move_targets_for (vm.find_row ("grp:%s".printf (g_work.id)));
        bool saw_other = false;
        foreach (var t in g_targets) {
            assert (t.id != g_work.id && t.id != g_sub.id);
            if (t.id == g_other.id) {
                saw_other = true;
            }
        }
        assert (saw_other);

        // Move repo into g_sub and inspect its move_targets_for exclusions and breadcrumb label.
        assert (vm.move_row (vm.find_row ("repo:/demo/ground-control-ui"), g_sub.id));
        var r_targets = vm.move_targets_for (vm.find_row ("repo:/demo/ground-control-ui"));
        bool saw_work = false;
        foreach (var t in r_targets) {
            assert (t.id != g_sub.id);
            if (t.id == g_work.id) {
                saw_work = true;
                assert (t.label == "Work");
            }
        }
        assert (saw_work);

        // Ensure nested child group label is "Work / Frontend" when moving Other.
        var other_targets = vm.move_targets_for (vm.find_row ("grp:%s".printf (g_other.id)));
        bool saw_nested_label = false;
        foreach (var t in other_targets) {
            if (t.id == g_sub.id) {
                saw_nested_label = (t.label == "Work / Frontend" && t.depth == 1);
            }
        }
        assert (saw_nested_label);

        vm2.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();

        // Ad-hoc unregistered current repository registers into target group on move_row.
        var adhoc_services = demo_like_services ();
        string adhoc_path = "/demo/odyssey-adhoc";
        adhoc_services.registry.remove (adhoc_path);
        var adhoc_settings = adhoc_services.settings;
        assert (adhoc_settings != null);
        RepositorySession? adhoc_sess = null;
        bool open_done = false;
        adhoc_services.open_repository.begin (GLib.File.new_for_path ("/demo/odyssey"), null, (o, r) => {
            try { adhoc_sess = adhoc_services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            open_done = true;
        });
        pump_until (() => open_done);
        adhoc_services.registry.remove ("/demo/odyssey");
        var adhoc_vm = new RepositoriesPanelViewModel (adhoc_services, adhoc_sess);
        var adhoc_cur = adhoc_vm.find_row ("repo:/demo/odyssey");
        var adhoc_grp = adhoc_services.registry.create_group ("AdhocGroup");
        assert (adhoc_cur != null && adhoc_cur.group_id == null);
        assert (adhoc_vm.move_row (adhoc_cur, adhoc_grp.id));
        assert (adhoc_services.registry.find_by_path ("/demo/odyssey") != null);
        assert (adhoc_services.registry.find_by_path ("/demo/odyssey").group_id == adhoc_grp.id);
        adhoc_vm.dispose_vm ();
        adhoc_services.shutdown ();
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
        // "Add Tag and Push" is offered only when there is a remote to push to.
        assert (tag_vm.show_alt_ok == (RemoteCommands.remote_for_tag (session) != null));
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
        assert ("Pushed 2 commits to origin/main" == NoGit.Services.RemoteSummaries.summarize_push (res_with_msgs, "origin", 2));
        var del_list = new Gee.ArrayList<NoGit.Git.PushRefResult> ();
        del_list.add (new NoGit.Git.PushRefResult (
            NoGit.Git.PushRefFlag.DELETED, "", "refs/heads/old", "[deleted]"));
        assert ("Deleted origin/old" == NoGit.Services.RemoteSummaries.summarize_push (new NoGit.Git.PushResult (del_list), "origin"));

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


    /* Task 7: the checkout handoff's buttons, the D6 check and the missing-folder variant. */
    private static void test_worktree_handoff_plan () {
        var tip = NoGit.Core.Oid.parse ("4e1167f1e2a8b2f3c4d5e6f708192a3b4c5d6e7f");
        assert (tip != null);
        var info = new NoGit.Core.WorktreeInfo (File.new_for_path ("/w/smartgit-login"), tip, "login",
                                                false, false, false, false, null, false, null, "smartgit-login");
        var plan = new WorktreeHandoffPlan ("login", new NoGit.Services.WorktreeSummary (info, "teal", false, false), tip);
        var labels = plan.labels;
        assert (labels.length == 4);
        assert (labels[0] == "Cancel" && labels[1] == "Check Out Detached Here");
        assert (labels[2] == "Open in New Window" && labels[3] == "Switch to smartgit-login");
        assert (plan.default_index == 3);
        assert (plan.choice_at (0) == HandoffChoice.CANCEL);
        assert (plan.choice_at (1) == HandoffChoice.DETACHED);
        assert (plan.choice_at (2) == HandoffChoice.NEW_WINDOW);
        assert (plan.choice_at (3) == HandoffChoice.SWITCH);
        assert (plan.choice_at (9) == HandoffChoice.CANCEL);
        assert (plan.option_label == "Always switch without asking");
        assert (plan.body.contains ("'login'") && plan.body.contains ("/w/smartgit-login"));
        assert (WorktreeHandoffPlan.SUPPRESS_ID == "worktree-handoff");

        // No tip loaded: no detached button.
        var no_tip = new WorktreeHandoffPlan ("login", new NoGit.Services.WorktreeSummary (info, "teal", false, false), null);
        assert (no_tip.labels.length == 3 && no_tip.choice_at (1) == HandoffChoice.NEW_WINDOW);

        // Folder gone: prune and check out here; nothing to switch to, so no check box.
        var gone = new NoGit.Core.WorktreeInfo (File.new_for_path ("/w/smartgit-old"), tip, "login",
                                                false, false, false, false, null, true, "gitdir file points to non-existent location", "smartgit-old");
        var stale = new WorktreeHandoffPlan ("login", new NoGit.Services.WorktreeSummary (gone, "teal", false, false), tip);
        assert (stale.folder_missing);
        assert (stale.labels.length == 3 && stale.labels[2] == "Prune and Check Out Here");
        assert (stale.choice_at (1) == HandoffChoice.DETACHED && stale.choice_at (2) == HandoffChoice.PRUNE_AND_SWITCH);
        assert (stale.option_label == null);
        assert (stale.body.contains ("no longer exists"));

        // A session: develop in another worktree gets a plan with its tip; the own branch none.
        var services = demo_like_services ();
        var session = open_demo_session (services);
        assert (BranchCommands.plan_handoff (session, "develop") == null);
        assert (wt_vm_add (session, new WorktreeAddRequest.existing_branch (File.new_for_path ("/demo/features-odyssey-dev"), "develop"), "purple").ok);
        wt_vm_refresh (session);
        var p = BranchCommands.plan_handoff (session, "develop");
        assert (p != null && p.worktree.display_name == "features-odyssey-dev" && p.tip != null);
        assert (BranchCommands.plan_handoff (session, session.head.branch) == null);
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/viewmodels/branches_panel", test_branches_panel);
        Test.add_func ("/viewmodels/graph_ref_filter", test_graph_ref_filter);
        Test.add_func ("/viewmodels/graph_filter_store", test_graph_filter_store);
        Test.add_func ("/viewmodels/branch_tree_folders", test_branch_tree_folders);
        Test.add_func ("/viewmodels/branch_tree_view_model", test_branch_tree_view_model);
        Test.add_func ("/viewmodels/repositories_panel", test_repositories_panel);
        Test.add_func ("/viewmodels/repositories_panel_move_and_drag", test_repositories_panel_move_and_drag);
        Test.add_func ("/viewmodels/repositories_panel_worktrees", test_repositories_panel_worktrees);
        Test.add_func ("/viewmodels/add_branch_and_input_dialog_vm",
            test_add_branch_and_input_dialog_view_models);
        Test.add_func ("/viewmodels/tags_and_stashes_vm",
            test_tags_and_stashes_view_models);
        Test.add_func ("/viewmodels/reset_revert_undo_and_recyclable_vm",
            test_reset_revert_undo_and_recyclable_vm);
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
        Test.add_func ("/viewmodels/worktree_switcher", test_worktree_switcher_vm);
        Test.add_func ("/viewmodels/worktrees_panel", test_worktrees_panel_vm);
        Test.add_func ("/viewmodels/new_worktree", test_new_worktree_vm);
        Test.add_func ("/viewmodels/remove_worktree", test_remove_worktree_vm);
        Test.add_func ("/viewmodels/branch_rows_worktree_markers_and_pills", test_branch_rows_worktree_markers_and_pills);
        Test.add_func ("/viewmodels/worktree_handoff_plan", test_worktree_handoff_plan);

        return Test.run ();
    }
}
