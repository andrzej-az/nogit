using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGitTests {

    private static void test_commit_details_links_and_refs () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var graph = new GraphPanelViewModel (session, services.settings);
        pump_until (() => !graph.loading && graph.row_count > 0);
        var head = graph.commit_at (graph.head_row ());
        assert (head.parents.size >= 1);
        var parent = graph.commit_at (graph.row_of_oid (head.parents.get (0).hex));
        assert (parent != null);

        var details = new CommitDetailsViewModel (session);
        details.graph = graph;

        // HEAD: full SHA, absolute date, its branch, and the parent as a link target.
        bool loaded = false;
        details.load_now.begin (head, (o, r) => { details.load_now.end (r); loaded = true; });
        pump_until (() => loaded);
        assert (details.full_id == head.oid.hex);
        assert (details.date_full.length == "2026-02-02 10:22".length);
        assert (details.parent_oids.size == head.parents.size);
        assert (Oid.equal (details.parent_oids.get (0), head.parents.get (0)));
        assert (session.head.branch != null && details.branch_names.contains (session.head.branch));
        foreach (var r in details.containing_branches) {
            assert (!Oid.equal (r.peeled, head.oid));
        }

        // Its parent: HEAD is a child, and HEAD's branch contains it.
        loaded = false;
        details.load_now.begin (parent, (o, r) => { details.load_now.end (r); loaded = true; });
        pump_until (() => loaded);
        assert (details.child_oids.contains (head.oid));
        bool on_head_branch = false;
        foreach (var r in details.containing_branches) {
            if (r.kind == RefKind.LOCAL_BRANCH && r.short_name == session.head.branch) {
                on_head_branch = true;
            }
        }
        assert (on_head_branch);
        assert (!details.branch_names.contains (session.head.branch));

        details.dispose_vm ();
        graph.dispose_vm ();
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

        // The commit menu of journal rows: enable rules come from each row's side of HEAD/upstream.
        int head_idx = -1;
        int incoming_idx = -1;
        int common_idx = -1;
        for (uint i = 0; i < vm.rows.get_n_items (); i++) {
            var row = (JournalRow) vm.rows.get_item (i);
            if (row.is_head) {
                head_idx = (int) i;
            } else if (row.state == "incoming") {
                incoming_idx = (int) i;
            } else if (row.state == "common" && common_idx < 0) {
                common_idx = (int) i;
            }
        }
        assert (head_idx >= 0 && incoming_idx >= 0 && common_idx >= 0);

        var hs = CommitMenuModel.build_for_journal (vm, head_idx, true);
        assert (CommitMenuModel.find (hs, "checkout").target == head.commit.oid.hex);
        assert (!menu_enabled (hs, "merge") && !menu_enabled (hs, "cherry_pick") && !menu_enabled (hs, "ff_merge"));
        assert (menu_enabled (hs, "revert") && menu_enabled (hs, "push_up_to"));
        assert (menu_enabled (hs, "edit_message") && menu_enabled (hs, "edit_author"));
        assert (menu_enabled (hs, "copy_id") && menu_enabled (hs, "format_patch"));
        // The journal holds no selection, so the multi-commit items stay off.
        assert (!menu_enabled (hs, "squash") && !menu_enabled (hs, "reorder"));
        // Without a graph in the window the rewriting actions cannot run.
        var hs_no_graph = CommitMenuModel.build_for_journal (vm, head_idx, false);
        assert (!menu_enabled (hs_no_graph, "edit_message") && !menu_enabled (hs_no_graph, "edit_author"));
        assert (!menu_enabled (hs_no_graph, "modify_commit") && menu_enabled (hs_no_graph, "revert"));

        var is_ = CommitMenuModel.build_for_journal (vm, incoming_idx, true);
        assert (menu_enabled (is_, "merge") && menu_enabled (is_, "cherry_pick"));
        assert (!menu_enabled (is_, "revert") && !menu_enabled (is_, "push_up_to") && !menu_enabled (is_, "edit_message"));
        // HEAD has outgoing commits, so no incoming commit descends from it.
        assert (!menu_enabled (is_, "ff_merge"));

        var cs = CommitMenuModel.build_for_journal (vm, common_idx, true);
        assert (!menu_enabled (cs, "cherry_pick") && !menu_enabled (cs, "push_up_to") && !menu_enabled (cs, "ff_merge"));
        assert (menu_enabled (cs, "reset") && menu_enabled (cs, "rebase_interactive") == (((JournalRow) vm.rows.get_item (common_idx)).commit.parents.size == 1));

        assert (CommitMenuModel.build_for_journal (vm, -1, true).size == 0);
        assert (CommitMenuModel.build_for_journal (vm, (int) vm.rows.get_n_items (), true).size == 0);

        vm.dispose_vm ();
        services.shutdown ();
    }


    private static bool menu_enabled (Gee.List<Gee.List<CommitMenuEntry>> sections, string id) {
        var e = CommitMenuModel.find (sections, id);
        assert (e != null);
        return e.enabled;
    }

    private static void test_commit_menu_rules () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new GraphPanelViewModel (session, services.settings);
        pump_until (() => !vm.loading && vm.row_count > 0);
        int head = vm.head_row ();
        var head_cm = vm.commit_at (head);
        assert (head_cm != null && head_cm.parents.size == 1);

        // Working Tree row keeps its own short menu.
        var wt = CommitMenuModel.build (vm, 0);
        assert (CommitMenuModel.find (wt, "commit") != null && CommitMenuModel.find (wt, "checkout") == null);

        // A right-click on a tag pill leads with Push and Rename/Delete Tag for that tag; elsewhere they are absent.
        assert (CommitMenuModel.find (CommitMenuModel.build (vm, head), "rename_tag") == null);
        var ts = CommitMenuModel.build (vm, head, "v1.0");
        var rt = CommitMenuModel.find (ts, "rename_tag");
        var dt = CommitMenuModel.find (ts, "delete_tag");
        assert (rt != null && rt.enabled && rt.action == "repo.rename_tag" && rt.target == "v1.0");
        assert (dt != null && dt.enabled && dt.action == "repo.delete_tag" && dt.target == "v1.0");
        var pt = CommitMenuModel.find (ts, "push_tag");
        var drt = CommitMenuModel.find (ts, "delete_remote_tag");
        assert (pt != null && pt.enabled && pt.action == "repo.push_tag" && pt.target == "v1.0");
        assert (drt != null && drt.enabled && drt.action == "repo.delete_remote_tag" && drt.target == "v1.0");
        assert (ts.get (0).get (0).id == "push_tag" && ts.get (1).get (0).id == "rename_tag");
        assert (CommitMenuModel.find (ts, "checkout") != null);
        assert (CommitMenuModel.find (CommitMenuModel.build (vm, 0, "v1.0"), "rename_tag") == null);

        // HEAD: nothing to merge, rebase onto or fast-forward to; rewriting and reverting apply.
        var hs = CommitMenuModel.build (vm, head);
        assert (vm.selected_index == head);
        assert (!menu_enabled (hs, "merge") && !menu_enabled (hs, "rebase_head_to") && !menu_enabled (hs, "ff_merge"));
        assert (!menu_enabled (hs, "cherry_pick"));
        assert (menu_enabled (hs, "revert") && menu_enabled (hs, "edit_message") && menu_enabled (hs, "edit_author"));
        assert (menu_enabled (hs, "modify_commit") && menu_enabled (hs, "rebase_interactive"));
        // New Worktree from Here… follows Add Branch… and targets the commit.
        var nw = CommitMenuModel.find (hs, "new_worktree");
        assert (nw != null && nw.enabled && nw.action == "repo.new_worktree_at" && nw.target == head_cm.oid.hex);
        var s1 = hs.get (0);
        for (int i = 0; i < s1.size; i++) {
            if (s1.get (i).id == "add_branch") {
                assert (i + 1 < s1.size && s1.get (i + 1).id == "new_worktree");
            }
        }
        assert (!menu_enabled (hs, "squash") && !menu_enabled (hs, "reorder"));
        Oid head_p0 = head_cm.parents.get (0);
        assert (CommitMenuModel.find (hs, "rebase_interactive").target == head_p0.hex);
        // The checked-out branch is ahead of its upstream, so HEAD can be pushed.
        var hb = vm.head_branch_ref ();
        assert (hb != null && hb.upstream != null && hb.upstream.ahead > 0);
        assert (vm.reachable_from_ref (head, hb.upstream.upstream_ref) != Ancestry.YES);
        assert (menu_enabled (hs, "push_up_to"));

        // HEAD's parent: an ancestor, so cherry-pick and merge are off and ancestry agrees.
        int parent = vm.row_of_oid (head_p0.hex);
        assert (parent > head);
        assert (vm.is_ancestor_of_head (parent) == Ancestry.YES);
        assert (vm.head_is_ancestor_of (parent) == Ancestry.NO);
        assert (vm.head_is_ancestor_of (head) == Ancestry.YES);
        var ps = CommitMenuModel.build (vm, parent);
        assert (!menu_enabled (ps, "merge") && !menu_enabled (ps, "cherry_pick"));
        assert (menu_enabled (ps, "reset") && menu_enabled (ps, "copy_id"));

        // A commit off HEAD's history: merge and cherry-pick apply, rewriting does not.
        int other = -1;
        for (int r = 1; r < vm.row_count && other < 0; r++) {
            if (vm.is_ancestor_of_head (r) == Ancestry.NO) {
                other = r;
            }
        }
        assert (other > 0);
        var os = CommitMenuModel.build (vm, other);
        assert (menu_enabled (os, "merge") && menu_enabled (os, "cherry_pick"));
        assert (!menu_enabled (os, "edit_message") && !menu_enabled (os, "revert") && !menu_enabled (os, "modify_commit"));
        assert (CommitMenuModel.find (os, "merge").target == vm.commit_at (other).oid.hex);

        // A child/parent pair of non-merge commits in HEAD's history: a linear chain, so Squash
        // and Reorder apply with ids oldest first.
        int child = -1, chain_parent = -1;
        string child_hex = "", parent_hex = "";
        for (int r = head; r < vm.row_count && child < 0; r++) {
            var c = vm.commit_at (r);
            if (c == null || c.parents.size != 1 || vm.is_ancestor_of_head (r) != Ancestry.YES) {
                continue;
            }
            Oid p0 = c.parents.get (0);
            int pr = vm.row_of_oid (p0.hex);
            if (pr > 0 && vm.commit_at (pr).parents.size == 1) {
                child = r;
                chain_parent = pr;
                child_hex = c.oid.hex;
                parent_hex = p0.hex;
            }
        }
        assert (child > 0);
        vm.select_single (child);
        vm.toggle_select (chain_parent);
        assert (vm.selection_is_linear_chain ());
        var ms = CommitMenuModel.build (vm, child);
        assert (vm.selected_row_count () == 2);
        assert (menu_enabled (ms, "squash") && menu_enabled (ms, "reorder"));
        assert (!menu_enabled (ms, "checkout") && !menu_enabled (ms, "edit_message"));
        assert (CommitMenuModel.find (ms, "squash").target == parent_hex + " " + child_hex);
        assert (CommitMenuModel.find (ms, "copy_id").target == parent_hex + "\n" + child_hex);
        assert (CommitMenuModel.find (ms, "cherry_pick").label == "Cherry-Pick 2 Commits…");

        // HEAD + its merge parent: a merge breaks the chain.
        vm.select_single (head);
        vm.toggle_select (parent);
        assert (!vm.selection_is_linear_chain ());
        assert (!menu_enabled (CommitMenuModel.build (vm, head), "squash"));

        // HEAD + a commit that is not its parent: not a chain.
        vm.select_single (head);
        vm.toggle_select (other);
        assert (!vm.selection_is_linear_chain ());
        var ns = CommitMenuModel.build (vm, head);
        assert (!menu_enabled (ns, "squash") && !menu_enabled (ns, "reorder"));
        // A worktree starts from one commit: off for a multi-selection.
        assert (CommitMenuModel.find (ns, "new_worktree") != null && !menu_enabled (ns, "new_worktree"));

        // Right-click outside the multi-selection drops it.
        CommitMenuModel.build (vm, parent);
        assert (vm.selected_row_count () == 1 && vm.selected_index == parent);
        services.shutdown ();
    }


    /* git's usual walk (tags included) minus one ref. */
    private static GraphRefFilter filter_hiding (RepositorySession session, string full_name) {
        var f = new GraphRefFilter ();
        f.begin_batch ();
        f.tags_default = true;
        foreach (var r in session.refs) {
            if (r.full_name == full_name) {
                f.set_ref_visible (r, false);
            }
        }
        f.end_batch ();
        return f;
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

        // Pill double-click actions: the checked-out branch and review refs do nothing; local
        // branches switch, remote branches switch/create tracking, tags check out their commit.
        string act, tgt;
        for (int pi = 0; pi < labels.length; pi++) {
            bool ok = vm.pill_switch_action (vm.head_row (), pi, out act, out tgt);
            assert ((kinds[pi] == "head" || labels[pi] == "review/keyboard-ready") ? !ok : ok);
        }
        assert (!vm.pill_switch_action (vm.head_row (), labels.length, out act, out tgt));
        assert (!vm.pill_switch_action (0, 0, out act, out tgt));   // Working Tree row
        bool saw_local = false, saw_remote = false, saw_tag = false;
        for (int r = 1; r < vm.row_count; r++) {
            string[] rl;
            string[] rk;
            vm.pills_at (r, out rl, out rk);
            for (int pi = 0; pi < rl.length; pi++) {
                bool ok = vm.pill_switch_action (r, pi, out act, out tgt);
                if (rk[pi] == "local") {
                    assert (ok && act == "repo.switch_branch" && rl[pi].has_suffix (tgt) && !tgt.has_prefix ("origin"));
                    saw_local = true;
                } else if (rk[pi] == "tag") {
                    assert (ok && act == "repo.checkout_commit" && tgt == vm.commit_at (r).oid.hex);
                    saw_tag = true;
                } else if (rk[pi] == "remote" && rl[pi].has_prefix ("origin/")) {
                    assert (ok && act == "repo.switch_remote" && tgt == rl[pi]);
                    saw_remote = true;
                }
            }
        }
        assert (saw_local && saw_remote && saw_tag);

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
        vm.set_ref_filter (filter_hiding (session, "refs/heads/develop"));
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


    /* Shown stashes are walked, without their "index on …" / "untracked files on …" helper commits. */
    private static void test_graph_stash_tips () {
        var rb = new RepoBuilder ();
        string repo = rb.build_stash ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.refs != null && session.stashes != null
                                         && session.stashes.size == 3, 3000));

        var graph = new GraphPanelViewModel (session, settings);
        var filter = new GraphRefFilter ();
        graph.set_ref_filter (filter);
        pump_until (() => !graph.loading && graph.commit_count > 0);
        // Stashes off by default: only the base commit.
        assert (graph.commit_count == 1);

        filter.set_category_visible (GraphRefFilter.STASH, true);
        pump_until (() => !graph.loading && graph.commit_count > 1);
        pump_until (() => !graph.loading);
        // Base + three stashes; no helper commits (two "index on", one "untracked files on").
        assert (graph.commit_count == 4);
        for (int i = 0; i < graph.row_count; i++) {
            var c = graph.commit_at (i);
            if (c != null) {
                assert (!c.subject.has_prefix ("index on ") && !c.subject.has_prefix ("untracked files on "));
            }
        }
        // One stash only: base + that stash.
        filter.set_category_visible (GraphRefFilter.STASH, false);
        filter.set_stash_visible (session.stashes.get (1), true);
        pump_until (() => !graph.loading && graph.commit_count == 2);
        assert (graph.commit_count == 2);

        graph.dispose_vm ();
        services.shutdown ();
        rb.cleanup ();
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
        // The Working Tree row sits directly above HEAD, whatever newer commits other branches have.
        assert (graph.working_tree_row () == graph.head_row () - 1);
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
        var hide_main = filter_hiding (session, "refs/heads/main");
        hide_main.head_visible = false;
        graph.set_ref_filter (hide_main);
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
            // Recyclable commits show in the graph (the Branches panel's Recyclable Commits box).
            var rec_graph = new GraphPanelViewModel (sess, settings);
            rec_graph.show_recyclable = true;
            assert (WatchHelpers.wait_until (() => !rec_graph.loading && rec_graph.row_of_oid (orphan_tip) >= 0, 5000));
            assert (rec_graph.is_recyclable_at (rec_graph.row_of_oid (orphan_tip)));
            assert (rec_graph.commit_count == 3);
            rec_graph.dispose_vm ();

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


    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/viewmodels/commit_files_changes", test_commit_files_changes);
        Test.add_func ("/viewmodels/commit_details_links_and_refs", test_commit_details_links_and_refs);
        Test.add_func ("/viewmodels/journal_panel", test_journal_panel);
        Test.add_func ("/viewmodels/graph_panel", test_graph_panel);
        Test.add_func ("/viewmodels/commit_menu_rules", test_commit_menu_rules);
        Test.add_func ("/viewmodels/graph_stash_tips", test_graph_stash_tips);
        Test.add_func ("/viewmodels/graph_working_tree_node", test_graph_working_tree_node);
        Test.add_func ("/viewmodels/commit_store_and_graph_row_store",
            test_commit_store_and_graph_row_store);
        Test.add_func ("/viewmodels/graph_filter_and_goto_cancel",
            test_graph_filter_and_goto_cancel);
        Test.add_func ("/viewmodels/reflog_and_recyclable_tips_5k",
            test_reflog_and_recyclable_tips_vm_and_5k_perf);

        return Test.run ();
    }
}
