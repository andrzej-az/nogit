using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGitTests {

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
        SubmoduleCommands.run_init_update.begin (session, { "libs/ui" }, true, true, SubmoduleUpdateMode.REMOTE_CHECKOUT, (o, r) => {
            assert (SubmoduleCommands.run_init_update.end (r).ok);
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
