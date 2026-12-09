using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private static Gtk.Application? _sm_app = null;

    private static Gtk.Application make_sm_app () {
        if (_sm_app == null) {
            _sm_app = new Gtk.Application ("dev.nogit.NoGit.SubmoduleWorkflowTest", ApplicationFlags.NON_UNIQUE);
            try {
                _sm_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register Gtk.Application: %s", e.message);
            }
        }
        return _sm_app;
    }

    private delegate bool SmPred ();

    private class CountingProgressSink : GLib.Object, ProgressSink {
        public int count { get; private set; default = 0; }
        private GLib.Cancellable? cancel_after;
        private int cancel_at;

        public CountingProgressSink (GLib.Cancellable? cancel_after = null, int cancel_at = 0) {
            this.cancel_after = cancel_after;
            this.cancel_at = cancel_at;
        }

        public void report (string phase, double fraction, string detail) {
            count++;
            if (cancel_after != null && cancel_at > 0 && count >= cancel_at) {
                cancel_after.cancel ();
            }
        }

        public void server_message (string line) {}
    }

    private static void wait_sm (string what, SmPred pred, int timeout_ms = 8000) {
        if (!WatchHelpers.wait_until (() => pred (), (uint) timeout_ms)) {
            error ("Timed out waiting for: %s", what);
        }
    }

    private static void drain_sm (int ms = 120) {
        WatchHelpers.settle ((uint) ms);
    }

    private static string make_sm_cfg () {
        try {
            return GLib.DirUtils.make_tmp ("nogit-sm-cfg-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
    }

    private static void rm_sm_dir (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            FileUtils.chmod (path, 0755);
            try {
                var d = Dir.open (path);
                string? name;
                while ((name = d.read_name ()) != null) {
                    rm_sm_dir (Path.build_filename (path, name));
                }
            } catch (GLib.FileError e) {
            }
            DirUtils.remove (path);
        } else {
            FileUtils.unlink (path);
        }
    }

    private static AppServices make_sm_services (string cfg_dir) {
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        return new AppServices (new CliBackend (), settings, cfg_dir, 0, true, false);
    }

    private static RepositorySession open_sm_repo (AppServices services, string path) {
        RepositorySession? sess = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (path), null, (o, r) => {
                try {
                    sess = services.open_repository.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        wait_sm ("session open & refresh", () => sess != null && !sess.is_refreshing && sess.head != null);
        return sess;
    }

    private static string create_bare_repo_with_commit (
        RepoBuilder rb,
        string name,
        string filename,
        string content,
        string msg
    ) {
        string bare = rb.new_dir (name + ".git");
        rb.git (bare, { "init", "--bare" });
        string seed = rb.build_empty ();
        rb.write_text (seed, filename, content);
        rb.git (seed, { "add", filename });
        rb.git (seed, { "commit", "-m", msg });
        string def_br = rb.git (seed, { "symbolic-ref", "--short", "HEAD" }).strip ();
        rb.git (seed, { "remote", "add", "origin", "file://" + bare });
        rb.git (seed, { "push", "-u", "origin", def_br });
        rb.git (bare, { "symbolic-ref", "HEAD", "refs/heads/" + def_br });
        return "file://" + bare;
    }

    private static void rb_fast_import (string dir, int count) {
        var sb = new GLib.StringBuilder ();
        for (int i = 1; i <= count; i++) {
            string body = "item %d\n".printf (i);
            sb.append ("commit refs/heads/main\n");
            sb.append ("mark :%d\n".printf (i));
            sb.append ("committer Bench <bench@example.com> %d +0000\n".printf (1700000000 + i * 60));
            string msg = "Commit %d\n".printf (i);
            sb.append ("data %zu\n%s".printf (msg.length, msg));
            if (i > 1) {
                sb.append ("from :%d\n".printf (i - 1));
            }
            sb.append ("M 100644 inline file.txt\n");
            sb.append ("data %zu\n%s".printf (body.length, body));
            sb.append ("\n");
        }
        try {
            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_SILENCE | GLib.SubprocessFlags.STDERR_SILENCE
            );
            launcher.set_cwd (dir);
            var proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            proc.communicate_utf8 (sb.str, null, null, null);
            assert (proc.get_successful ());
        } catch (GLib.Error e) {
            error (e.message);
        }
    }

    // 1. BSP end-to-end fixture: 6 submodules + 1 nested + file:// remotes + all §1 workflows.
    private static void test_bsp_end_to_end_workflow () {
        var rb = new RepoBuilder ();
        string cfg = make_sm_cfg ();
        try {
            // Create bare upstream remotes for nested + 6 direct submodules + parent
            string r_nested = create_bare_repo_with_commit (rb, "third-party", "tp.txt", "v2.8.0\n", "Third-party 2.8.0");
            string seed_tp = rb.new_dir ("seed-tp");
            rb.git (seed_tp, { "clone", r_nested, "." });
            rb.git (seed_tp, { "tag", "v2.8.0" });
            rb.git (seed_tp, { "push", "--tags" });

            string r_core = create_bare_repo_with_commit (rb, "core", "core.txt", "core\n", "Core init");
            string seed_core = rb.new_dir ("seed-core");
            rb.git (seed_core, { "-c", "protocol.file.allow=always", "clone", r_core, "." });
            rb.git (seed_core, { "checkout", "-b", "develop" });
            rb.git (seed_core, { "-c", "protocol.file.allow=always", "submodule", "add", r_nested, "third-party" });
            rb.git (seed_core, { "-C", "third-party", "checkout", "v2.8.0" });
            rb.git (seed_core, { "commit", "-am", "Add nested third-party at v2.8.0" });
            rb.git (seed_core, { "push", "-u", "origin", "develop" });
            string r_core_head = rb.git (seed_core, { "rev-parse", "develop" }).strip ();
            // Advance one more commit for v2 pointer bump later
            rb.write_text (seed_core, "core2.txt", "core v2\n");
            rb.git (seed_core, { "add", "core2.txt" });
            rb.git (seed_core, { "commit", "-m", "Core v2" });
            rb.git (seed_core, { "push", "origin", "develop" });

            string r_a = create_bare_repo_with_commit (rb, "libA", "a.txt", "a1\n", "libA initial");
            string seed_a = rb.new_dir ("seed-a");
            rb.git (seed_a, { "clone", r_a, "." });
            rb.git (seed_a, { "checkout", "-b", "develop" });
            rb.write_text (seed_a, "a.txt", "a-dev\n");
            rb.git (seed_a, { "commit", "-am", "libA develop" });
            rb.git (seed_a, { "push", "-u", "origin", "develop" });

            string r_b = create_bare_repo_with_commit (rb, "libB", "b.txt", "b1\n", "libB initial");
            string seed_b = rb.new_dir ("seed-b");
            rb.git (seed_b, { "clone", r_b, "." });
            rb.git (seed_b, { "checkout", "-b", "scarthgap" });
            rb.write_text (seed_b, "b.txt", "b-scarthgap\n");
            rb.git (seed_b, { "commit", "-am", "libB scarthgap" });
            rb.git (seed_b, { "push", "-u", "origin", "scarthgap" });

            string r_c = create_bare_repo_with_commit (rb, "libC", "c.txt", "c1\n", "libC base");
            string seed_c = rb.new_dir ("seed-c");
            rb.git (seed_c, { "clone", r_c, "." });
            rb.git (seed_c, { "tag", "poky" });
            rb.write_text (seed_c, "c.txt", "c2\n");
            rb.git (seed_c, { "commit", "-am", "libC detached step" });
            string c_det = rb.git (seed_c, { "rev-parse", "HEAD" }).strip ();
            rb.write_text (seed_c, "c.txt", "c3\n");
            rb.git (seed_c, { "commit", "-am", "libC tip beyond detached" });
            rb.git (seed_c, { "push", "origin", "--all" });
            rb.git (seed_c, { "push", "origin", "--tags" });

            string r_d = create_bare_repo_with_commit (rb, "libD", "d.txt", "d1\n", "libD initial");
            string r_e = create_bare_repo_with_commit (rb, "libE", "e.txt", "e1\n", "libE initial");
            string r_extra = create_bare_repo_with_commit (rb, "libExtra", "x.txt", "x1\n", "libExtra initial");

            // Assemble parent BSP repo and push to parent.git bare remote
            string parent_bare = rb.new_dir ("parent.git");
            rb.git (parent_bare, { "init", "--bare" });
            string build_parent = rb.build_empty ();
            rb.write_text (build_parent, "README.md", "BSP root\n");
            rb.git (build_parent, { "add", "README.md" });
            rb.git (build_parent, { "commit", "-m", "Root init" });
            string def_br = rb.git (build_parent, { "symbolic-ref", "--short", "HEAD" }).strip ();

            rb.git (build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", "-b", "develop", r_a, "mods/libA" });
            rb.git (build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", "-b", "scarthgap", r_b, "mods/libB" });
            rb.git (build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", r_c, "mods/libC" });
            rb.git (build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", r_d, "mods/libD" });
            rb.git (build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", r_e, "mods/libE" });
            rb.git (build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", "-b", "develop", r_core, "mods/core" });
            rb.git (build_parent, { "-C", "mods/core", "checkout", r_core_head });
            rb.git (build_parent, { "-C", "mods/libC", "checkout", c_det });
            rb.git (build_parent, { "commit", "-am", "Add 6 BSP submodules" });
            rb.git (build_parent, { "remote", "add", "origin", "file://" + parent_bare });
            rb.git (build_parent, { "push", "-u", "origin", def_br });

            // Create release-v2 branch advancing mods/core and mods/libB
            rb.write_text (seed_b, "b.txt", "b-v2\n");
            rb.git (seed_b, { "commit", "-am", "libB v2" });
            rb.git (seed_b, { "push", "origin", "scarthgap" });
            rb.git (build_parent, { "checkout", "-b", "release-v2" });
            rb.git (build_parent, { "-c", "protocol.file.allow=always", "submodule", "update", "--remote", "mods/core", "mods/libB" });
            rb.git (build_parent, { "commit", "-am", "Bump core + libB for release-v2" });
            rb.git (build_parent, { "push", "-u", "origin", "release-v2" });
            rb.git (build_parent, { "checkout", def_br });
            rb.git (parent_bare, { "symbolic-ref", "HEAD", "refs/heads/" + def_br });

            // Clone fresh working copy keeping mods/libD uninitialised initially!
            string work = rb.new_dir ("bsp-work");
            rb.git (rb.root_tmp, { "-c", "protocol.file.allow=always", "clone", "file://" + parent_bare, work });
            // Initialise 5 submodules + nested, leave mods/libD uninitialised
            rb.git (work, { "-c", "protocol.file.allow=always", "submodule", "update", "--init", "--recursive",
                            "mods/libA", "mods/libB", "mods/libC", "mods/libE", "mods/core" });
            // Allow file:// in worktree repo config for in-app operations
            rb.git (work, { "config", "protocol.file.allow", "always" });
            // Match labels requested in Exit Criterion 1:
            rb.git (Path.build_filename (work, "mods/libA"), { "checkout", "develop" });
            rb.git (Path.build_filename (work, "mods/core"), { "checkout", "develop" });
            rb.git (Path.build_filename (work, "mods/libB"), { "checkout", "origin/scarthgap" });
            rb.git (Path.build_filename (work, "mods/libC"), { "checkout", c_det });

            // Open parent in Log + Working Tree windows
            var services = make_sm_services (cfg);
            services.registry.add (work);
            var session = open_sm_repo (services, work);
            var app = make_sm_app ();
            var nav = Navigator.get_default ();
            var orig_srv = nav.services;
            nav.services = services;

            Gtk.Window log_win;
            Gtk.Window wt_win;
            try {
                log_win = nav.build_window_for ("log_window", app, new ViewContext (services, session, false, false));
                wt_win = nav.build_window_for ("working_tree_window", app, new ViewContext (services, session, false, false));
            } catch (GLib.Error e) {
                error (e.message);
            }
            log_win.present ();
            var log_view = View.for_window (log_win) as LogWindowView;
            assert (log_view != null && log_view.repositories_vm != null);

            wt_win.present ();
            var wt_view = View.for_window (wt_win) as WorkingTreeView;
            assert (wt_view != null);
            drain_sm (150);

            var rvm = log_view.repositories_vm;
            wait_sm ("repo tree populated", () => rvm.find_submodule_row ("mods/libD") != null);

            // Check tree labels (branch develop, tag v2.8.0, remote origin/scarthgap, detached describe, uninitialised)
            var row_a = rvm.find_submodule_row ("mods/libA");
            var row_b = rvm.find_submodule_row ("mods/libB");
            var row_core = rvm.find_submodule_row ("mods/core");
            var row_tp = rvm.find_submodule_row ("mods/core/third-party");
            var row_c = rvm.find_submodule_row ("mods/libC");
            var row_d = rvm.find_submodule_row ("mods/libD");
            assert (row_a != null && row_a.label == "develop");
            assert (row_b != null && row_b.label == "origin/scarthgap");
            assert (row_core != null && row_core.label == "develop");
            assert (row_tp != null && "v2.8.0" in row_tp.label);
            assert (row_c != null && "poky" in row_c.label);
            assert (row_d != null && row_d.uninitialised);

            // Dirty submodule makes submodule + parent bold, clears on commit
            rb.write_text (Path.build_filename (work, "mods/libA"), "a.txt", "edited-in-libA\n");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            wait_sm ("bold dirty submodule and parent", () => {
                var ra = rvm.find_submodule_row ("mods/libA");
                var pr = rvm.find_row ("repo:" + PathUtil.canonical_path (work));
                return ra != null && ra.bold && pr != null && pr.bold;
            });
            rb.git (Path.build_filename (work, "mods/libA"), { "commit", "-am", "Commit inside libA" });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            wait_sm ("libA no longer bold after commit", () => {
                var ra = rvm.find_submodule_row ("mods/libA");
                return ra != null && !ra.bold;
            });

            // Revert libA, libB, and mods/core pointers to recorded so parent is clean, deinit nested child too,
            // verify uninitialised notice (#8), then Initialise all via SubmoduleCommands (#1)
            string a_rec = ((Oid) row_a.recorded_oid).hex;
            string b_rec = ((Oid) row_b.recorded_oid).hex;
            string core_rec = ((Oid) row_core.recorded_oid).hex;
            rb.git (Path.build_filename (work, "mods/libA"), { "checkout", a_rec });
            rb.git (Path.build_filename (work, "mods/libB"), { "checkout", b_rec });
            rb.git (Path.build_filename (work, "mods/core"), { "checkout", core_rec });
            rb.git (Path.build_filename (work, "mods/core"), { "submodule", "deinit", "-f", "third-party" });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            var uninit_banner = new SubmoduleSyncBannerViewModel (session, services.settings);
            wait_sm ("uninitialised notice visible", () => uninit_banner.visible && uninit_banner.is_uninitialised_notice);
            assert (uninit_banner.action_label == "Initialise");

            // Initialise all via UI command path -> must be recursive (initialises nested third-party too!)
            TestAsync.run ((done) => {
                SubmoduleCommands.run_init_update.begin (session, null, true, true, SubmoduleUpdateMode.RECORDED, (o, r) => {
                    assert (SubmoduleCommands.run_init_update.end (r).ok);
                    done ();
                });
            });
            wait_sm ("mods/libD and nested third-party initialised", () => {
                var rd = rvm.find_submodule_row ("mods/libD");
                var rtp = rvm.find_submodule_row ("mods/core/third-party");
                return rd != null && !rd.uninitialised && rtp != null && !rtp.uninitialised && !uninit_banner.visible;
            });
            uninit_banner.dispose_vm ();

            // SubmoduleChangeViewModel.init_submodule (Finding #3) works on uninitialised submodule
            rb.git (work, { "submodule", "deinit", "-f", "mods/libD" });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            var card_init_vm = new SubmoduleChangeViewModel (session, "mods/libD", true, false);
            TestAsync.run ((done) => {
                card_init_vm.init_submodule.begin ((o, r) => {
                    assert (card_init_vm.init_submodule.end (r).ok);
                    done ();
                });
            });
            assert (FileUtils.test (Path.build_filename (work, "mods/libD/.git"), FileTest.EXISTS));

            // "Update to remote branch" driven through SubmoduleCommands (Finding #1)
            rb.write_text (seed_b, "b.txt", "b-remote-tip\n");
            rb.git (seed_b, { "commit", "-am", "libB remote tip" });
            rb.git (seed_b, { "push", "origin", "scarthgap" });
            string b_remote_tip = rb.git (seed_b, { "rev-parse", "scarthgap" }).strip ();
            TestAsync.run ((done) => {
                SubmoduleCommands.run_init_update.begin (
                    session, { "mods/libB" }, true, true, SubmoduleUpdateMode.REMOTE_CHECKOUT,
                    (o, r) => {
                        assert (SubmoduleCommands.run_init_update.end (r).ok);
                        done ();
                    }
                );
            });
            assert (rb.git (Path.build_filename (work, "mods/libB"), { "rev-parse", "HEAD" }).strip () == b_remote_tip);
            // Parent sees "new commits"; test staging + staged discard (#10) back to HEAD recorded OID!
            TestAsync.run ((done) => {
                var st_paths = new Gee.ArrayList<string> ();
                st_paths.add ("mods/libB");
                session.operations.stage.begin (st_paths, (o, r) => {
                    assert (session.operations.stage.end (r).ok);
                    done ();
                });
            });
            Oid? discard_target = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.resolve_discard_target_oid.begin (session, "mods/libB", true, (o, r) => {
                    discard_target = SubmoduleCommands.resolve_discard_target_oid.end (r);
                    done ();
                });
            });
            assert (discard_target != null && ((Oid) discard_target).hex != b_remote_tip);
            TestAsync.run ((done) => {
                var unst = new Gee.ArrayList<string> ();
                unst.add ("mods/libB");
                SubmoduleCommands.discard_submodule_pointers.begin (session, { "mods/libB" }, unst, (o, r) => {
                    assert (SubmoduleCommands.discard_submodule_pointers.end (r).ok);
                    done ();
                });
            });
            assert (rb.git (Path.build_filename (work, "mods/libB"), { "rev-parse", "HEAD" }).strip () == ((Oid) discard_target).hex);

            // Detached-work guard blocks silent discard when detached commit exists in mods/libC
            rb.write_text (Path.build_filename (work, "mods/libC"), "local.txt", "detached commit\n");
            rb.git (Path.build_filename (work, "mods/libC"), { "add", "local.txt" });
            rb.git (Path.build_filename (work, "mods/libC"), { "commit", "-m", "Detached local work" });
            SubmoduleGuardPlan? gp = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.plan_guard.begin (session, SubmoduleGuardActionKind.UPDATE, { "mods/libC" }, (o, r) => {
                    gp = SubmoduleCommands.plan_guard.end (r);
                    done ();
                });
            });
            assert (gp != null && gp.has_risk && gp.risks.get (0).detached_commit_count >= 1);
            // Reset libC back before branch switch test
            rb.git (Path.build_filename (work, "mods/libC"), { "checkout", c_det });

            // Switch parent to release-v2 -> SubmoduleSyncBanner shows count == 2 -> guarded Update clears it
            var banner = new SubmoduleSyncBannerViewModel (session, services.settings);
            TestAsync.run ((done) => {
                session.operations.switch_to.begin (new SwitchTarget.remote ("origin/release-v2", "release-v2"), false, false, (o, r) => {
                    var res = session.operations.switch_to.end (r);
                    assert (res.ok);
                    done ();
                });
            });
            wait_sm ("sync banner shows 2 out-of-sync submodules", () => banner.visible && banner.count == 2);
            OpOutcome? upd_out = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.run_init_update.begin (
                    session, banner.out_of_sync_paths (), true, true, SubmoduleUpdateMode.RECORDED,
                    (o, r) => {
                        upd_out = SubmoduleCommands.run_init_update.end (r);
                        done ();
                    }
                );
            });
            assert (upd_out != null && upd_out.ok);
            wait_sm ("sync banner hides after update", () => !banner.visible);
            banner.dispose_vm ();

            // Commit inside mods/libB -> WorkingTree "new commits" + SubmoduleChangeCard -> stage & commit parent + push warning!
            rb.git (Path.build_filename (work, "mods/libB"), { "checkout", "scarthgap" });
            rb.write_text (Path.build_filename (work, "mods/libB"), "b.txt", "local-unpushed-in-libB\n");
            rb.git (Path.build_filename (work, "mods/libB"), { "commit", "-am", "Unpushed libB commit" });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            wait_sm ("WorkingTree shows mods/libB new commits", () => {
                var wvm = wt_view.working_tree_vm;
                if (wvm == null) return false;
                for (uint i = 0; i < wvm.unstaged.get_n_items (); i++) {
                    var wr = (WorkingFileRow) wvm.unstaged.get_item (i);
                    if (wr.path == "mods/libB" && wr.is_submodule && "new commits" in wr.state_text) {
                        wt_view.changes_vm.show_working_file (wr);
                        return true;
                    }
                }
                return false;
            });
            wait_sm ("SubmoduleChangeCard populated", () => wt_view.changes_vm.submodule_change != null
                && wt_view.changes_vm.submodule_change.brings_in.get_n_items () >= 1);

            // Stage & commit pointer in parent, then verify push warning detects unpushed submodule commit
            TestAsync.run ((done) => {
                var paths = new Gee.ArrayList<string> ();
                paths.add ("mods/libB");
                session.operations.stage.begin (paths, (o, r) => {
                    assert (session.operations.stage.end (r).ok);
                    var creq = new CommitRequest () { message = "Record unpushed libB" };
                    session.operations.commit.begin (creq, (o2, r2) => {
                        assert (session.operations.commit.end (r2).ok);
                        done ();
                    });
                });
            });
            Gee.List<string>? unpushed_warn = null;
            TestAsync.run ((done) => {
                RemoteCommands.check_unpushed_submodule_pointers.begin (session, null, (o, r) => {
                    unpushed_warn = RemoteCommands.check_unpushed_submodule_pointers.end (r);
                    done ();
                });
            });
            assert (unpushed_warn != null && unpushed_warn.size == 1 && "mods/libB" in unpushed_warn.get (0));
            // Push libB upstream -> warning clears!
            rb.git (Path.build_filename (work, "mods/libB"), { "push", "origin", "scarthgap" });
            TestAsync.run ((done) => {
                RemoteCommands.check_unpushed_submodule_pointers.begin (session, null, (o, r) => {
                    unpushed_warn = RemoteCommands.check_unpushed_submodule_pointers.end (r);
                    done ();
                });
            });
            assert (unpushed_warn != null && unpushed_warn.size == 0);

            // AddSubmoduleViewModel + 2-step remove
            var add_vm = new AddSubmoduleViewModel (session);
            add_vm.url = r_extra;
            add_vm.sub_path = "mods/libExtra";
            bool added = false;
            add_vm.add_async.begin ((o, r) => { added = add_vm.add_async.end (r); });
            wait_sm ("submodule added", () => added);
            add_vm.dispose_vm ();
            assert (FileUtils.test (Path.build_filename (work, "mods/libExtra/x.txt"), FileTest.IS_REGULAR));

            TestAsync.run ((done) => {
                var creq = new CommitRequest () { message = "Commit added libExtra" };
                session.operations.commit.begin (creq, (o, r) => {
                    assert (session.operations.commit.end (r).ok);
                    done ();
                });
            });
            SubmoduleRemoveInfo? rm_info = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.inspect_remove.begin (session, "mods/libExtra", (o, r) => {
                    rm_info = SubmoduleCommands.inspect_remove.end (r);
                    done ();
                });
            });
            assert (rm_info != null);
            TestAsync.run ((done) => {
                SubmoduleCommands.run_remove_worktree.begin (session, "mods/libExtra", true, (o, r) => {
                    assert (SubmoduleCommands.run_remove_worktree.end (r).ok);
                    done ();
                });
            });
            assert (!FileUtils.test (Path.build_filename (work, "mods/libExtra"), FileTest.EXISTS));
            assert (rm_info.modules_dir_path != null && FileUtils.test (rm_info.modules_dir_path, FileTest.IS_DIR)); // Kept by step 1!
            TestAsync.run ((done) => {
                SubmoduleCommands.delete_modules_dir.begin (session, rm_info, false, (o, r) => {
                    var del_res = SubmoduleCommands.delete_modules_dir.end (r);
                    if (del_res.needs_permanent_confirm) {
                        assert (FileUtils.test (rm_info.modules_dir_path, FileTest.IS_DIR));
                        SubmoduleCommands.delete_modules_dir.begin (session, rm_info, true, (o2, r2) => {
                            assert (SubmoduleCommands.delete_modules_dir.end (r2).deleted);
                            done ();
                        });
                    } else {
                        assert (del_res.deleted);
                        done ();
                    }
                });
            });
            assert (!FileUtils.test (rm_info.modules_dir_path, FileTest.EXISTS));

            // Merge conflict in a submodule -> ConflictSolverViewModel -> resolve
            rb.git (work, { "checkout", "-b", "merge-branch" });
            rb.write_text (Path.build_filename (work, "mods/libE"), "e.txt", "e-branch\n");
            rb.git (Path.build_filename (work, "mods/libE"), { "commit", "-am", "libE branch bump" });
            rb.git (work, { "commit", "-am", "Bump libE on merge-branch" });
            string e_branch_hex = rb.git (Path.build_filename (work, "mods/libE"), { "rev-parse", "HEAD" }).strip ();
            rb.git (work, { "checkout", "release-v2" });
            rb.git (work, { "-c", "protocol.file.allow=always", "submodule", "update", "mods/libE" });
            rb.write_text (Path.build_filename (work, "mods/libE"), "e.txt", "e-main\n");
            rb.git (Path.build_filename (work, "mods/libE"), { "commit", "-am", "libE main bump" });
            rb.git (work, { "commit", "-am", "Bump libE on release-v2" });
            rb.git (work, { "merge", "--no-ff", "merge-branch" }, null, null, true);
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            var cs_vm = new ConflictSolverViewModel (session, services.settings, new FileTarget ("mods/libE"));
            wait_sm ("ConflictSolver submodule loaded", () => !cs_vm.loading && cs_vm.is_submodule_conflict);
            Oid? parsed_eb = Oid.parse (e_branch_hex);
            assert (parsed_eb != null);
            TestAsync.run ((done) => {
                cs_vm.resolve_submodule_commit.begin ((Oid) parsed_eb, true, (o, r) => {
                    assert (cs_vm.resolve_submodule_commit.end (r).ok);
                    done ();
                });
            });
            assert (cs_vm.all_conflicts_resolved);
            cs_vm.dispose_vm ();

            // Recursive pull brings new upstream commit from file:// remote + submodule commit
            rb.write_text (seed_core, "core3.txt", "remote pull core\n");
            rb.git (seed_core, { "add", "core3.txt" });
            rb.git (seed_core, { "commit", "-m", "Core upstream update" });
            rb.git (seed_core, { "push", "origin", "develop" });
            rb.git (build_parent, { "checkout", "release-v2" });
            rb.git (build_parent, { "-c", "protocol.file.allow=always", "submodule", "update", "--remote", "mods/core" });
            rb.git (build_parent, { "commit", "-am", "Upstream release-v2 bump" });
            rb.git (build_parent, { "push", "origin", "release-v2" });
            // Reset back to origin/release-v2 before verifying recursive pull brings upstream core3.txt
            rb.git (work, { "merge", "--abort" }, null, null, true);
            rb.git (work, { "reset", "--hard", "origin/release-v2" });
            rb.git (work, { "-c", "protocol.file.allow=always", "submodule", "update", "mods/libE" });
            var pull_req = new PullRequest () {
                remote = "origin",
                branch = "release-v2",
                mode = PullMode.MERGE,
                recurse_submodules = true
            };
            var pre_rec = SubmoduleCommands.snapshot_recorded_oids (session);
            TestAsync.run ((done) => {
                session.operations.pull.begin (pull_req, false, true, (o, r) => {
                    assert (session.operations.pull.end (r).ok);
                    done ();
                });
            });
            string[] post_changed = SubmoduleCommands.changed_submodules_after_pull (session, pre_rec);
            assert ("mods/core" in post_changed);
            TestAsync.run ((done) => {
                SubmoduleCommands.plan_guard.begin (session, SubmoduleGuardActionKind.SWITCH_OR_PULL, post_changed, (o, r) => {
                    var gp_pull = SubmoduleCommands.plan_guard.end (r);
                    assert (!gp_pull.has_risk);
                    SubmoduleCommands.run_init_update.begin (
                        session, post_changed, false, true, SubmoduleUpdateMode.RECORDED,
                        (o2, r2) => {
                            assert (SubmoduleCommands.run_init_update.end (r2).ok);
                            done ();
                        }
                    );
                });
            });
            assert (FileUtils.test (Path.build_filename (work, "mods/core/core3.txt"), FileTest.IS_REGULAR));

            wt_win.close ();
            wt_win.destroy ();
            log_win.close ();
            log_win.destroy ();
            drain_sm ();
            nav.services = orig_srv;
            services.shutdown ();
        } finally {
            rm_sm_dir (cfg);
            rb.cleanup ();
        }
    }

    // 2. Live watcher detects external edits, commits, and `submodule update --remote` in terminal.
    private static void test_watcher_terminal_updates () {
        var rb = new RepoBuilder ();
        string cfg = make_sm_cfg ();
        try {
            string r_sub = create_bare_repo_with_commit (rb, "watch-sub", "w.txt", "v1\n", "Initial w");
            string seed_w = rb.new_dir ("seed-w");
            rb.git (seed_w, { "clone", r_sub, "." });

            string work = rb.build_empty ();
            rb.write_text (work, "root.txt", "root\n");
            rb.git (work, { "add", "root.txt" });
            rb.git (work, { "commit", "-m", "root" });
            rb.git (work, { "-c", "protocol.file.allow=always", "submodule", "add", r_sub, "sub/w" });
            rb.git (work, { "commit", "-m", "add sub/w" });
            rb.git (work, { "config", "protocol.file.allow", "always" });

            var services = make_sm_services (cfg);
            var session = open_sm_repo (services, work);
            var app = make_sm_app ();
            var nav = Navigator.get_default ();
            var orig_srv = nav.services;
            nav.services = services;
            Gtk.Window log_win;
            try {
                log_win = nav.build_window_for ("log_window", app, new ViewContext (services, session, false, false));
            } catch (GLib.Error e) {
                error (e.message);
            }
            log_win.present ();
            var log_view = View.for_window (log_win) as LogWindowView;
            assert (log_view != null && log_view.repositories_vm != null);
            drain_sm (120);

            var watcher = session.get_watcher ();
            assert (watcher != null);
            assert (watcher.classify_git_file (
                GLib.File.new_for_path (Path.build_filename (work, ".git/modules/sub/w/HEAD"))
            ) == RefreshScope.SUBMODULES);
            assert (watcher.classify_git_file (
                GLib.File.new_for_path (Path.build_filename (work, ".git/modules/sub/w/objects/ab/cd"))
            ) == RefreshScope.NONE);

            // External terminal edit + commit inside submodule -> watcher updates panel automatically
            rb.write_text (Path.build_filename (work, "sub/w"), "w.txt", "v2-term\n");
            rb.git (Path.build_filename (work, "sub/w"), { "commit", "-am", "External sub commit" });
            string expected_head = rb.git (Path.build_filename (work, "sub/w"), { "rev-parse", "HEAD" }).strip ();
            wait_sm ("watcher picked up external submodule HEAD commit", () => {
                var r = log_view.repositories_vm.find_submodule_row ("sub/w");
                return r != null && r.checked_out_oid != null
                    && ((Oid) r.checked_out_oid).hex == expected_head;
            }, 8000);

            // External `git submodule update --remote` -> watcher updates panel
            rb.write_text (seed_w, "w.txt", "v3-remote\n");
            rb.git (seed_w, { "commit", "-am", "Remote advance" });
            rb.git (seed_w, { "push", "origin", "HEAD" });
            rb.git (work, { "-c", "protocol.file.allow=always", "submodule", "update", "--remote", "sub/w" });
            string expected_rem = rb.git (Path.build_filename (work, "sub/w"), { "rev-parse", "HEAD" }).strip ();
            assert (expected_rem != expected_head);
            wait_sm ("watcher picked up terminal submodule update --remote", () => {
                var r = log_view.repositories_vm.find_submodule_row ("sub/w");
                return r != null && r.checked_out_oid != null
                    && ((Oid) r.checked_out_oid).hex == expected_rem;
            }, 8000);

            log_win.close ();
            log_win.destroy ();
            drain_sm ();
            nav.services = orig_srv;
            services.shutdown ();
        } finally {
            rm_sm_dir (cfg);
            rb.cleanup ();
        }
    }

    // 3. 30-submodule (6 with 2 nested each) perf benchmark + recursive update progress & cancel.
    private static void test_30_submodules_perf_and_cancel () {
        var rb = new RepoBuilder ();
        string cfg = make_sm_cfg ();
        try {
            // Fast-import 2 shared base bare templates (fast, realistic) -> clone as 30 submodules
            string leaf_bare = rb.new_dir ("leaf.git");
            rb.git (leaf_bare, { "init", "--bare" });
            string leaf_seed = rb.build_empty ();
            rb_fast_import (leaf_seed, 3);
            rb.git (leaf_seed, { "checkout", "-f", "main" });
            rb.git (leaf_seed, { "push", "file://" + leaf_bare, "main" });
            rb.git (leaf_bare, { "symbolic-ref", "HEAD", "refs/heads/main" });

            // Create 6 mid-level repos, each with 2 nested submodules (6 * (1 + 2) = 18 submodules)
            string[] mid_urls = new string[6];
            for (int m = 0; m < 6; m++) {
                string mid_bare = rb.new_dir ("mid%d.git".printf (m));
                rb.git (mid_bare, { "init", "--bare" });
                string mid_seed = rb.build_empty ();
                rb_fast_import (mid_seed, 2);
                rb.git (mid_seed, { "checkout", "-f", "main" });
                rb.git (mid_seed, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + leaf_bare, "n1" });
                rb.git (mid_seed, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + leaf_bare, "n2" });
                rb.git (mid_seed, { "commit", "-m", "Add 2 nested" });
                rb.git (mid_seed, { "push", "file://" + mid_bare, "main" });
                rb.git (mid_bare, { "symbolic-ref", "HEAD", "refs/heads/main" });
                mid_urls[m] = "file://" + mid_bare;
            }

            // Build parent with those 6 mid-level submodules + 12 direct leaf submodules = 30 total!
            string parent = rb.build_empty ();
            rb_fast_import (parent, 2);
            rb.git (parent, { "checkout", "-f", "main" });
            for (int m = 0; m < 6; m++) {
                rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", mid_urls[m], "grp/mid%d".printf (m) });
            }
            for (int d = 0; d < 12; d++) {
                rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + leaf_bare, "leaf/sub%02d".printf (d) });
            }
            rb.git (parent, { "commit", "-m", "Add 18 top + 12 nested = 30 submodules" });
            rb.git (parent, { "config", "protocol.file.allow", "always" });

            var services = make_sm_services (cfg);
            services.registry.add (parent);

            int64 t0 = GLib.get_monotonic_time ();
            RepositorySession? session = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (GLib.File.new_for_path (parent), null, (o, r) => {
                    try {
                        session = services.open_repository.end (r);
                        done ();
                    } catch (GLib.Error e) {
                        done (e);
                    }
                });
            });
            wait_sm ("30 submodules loaded", () => session != null && session.submodules != null && session.submodules.size == 18, 10000);

            int64 tree_t0 = GLib.get_monotonic_time ();
            var rvm = new RepositoriesPanelViewModel (services, session);
            double tree_ms = (GLib.get_monotonic_time () - tree_t0) / 1000.0;
            // Opening / building the 30-submodule tree model must stay well under 300ms
            assert (tree_ms <= 300.0);
            assert (rvm.find_submodule_row ("grp/mid5/n2") != null);

            // Check no main-loop stalls > 50ms while settling labels
            PerfMonitor perf = new PerfMonitor ();
            perf.start ();
            drain_sm (150);
            perf.stop ();
            assert (perf.stall_count == 0);

            // Recursive update reports per-submodule progress and supports cancellation
            var cancel = new GLib.Cancellable ();
            var perf_sink = new CountingProgressSink (cancel, 2);
            bool upd_finished = false;
            session.git_operations.submodule_init_update.begin (
                session.info,
                null,
                true,
                true,
                SubmoduleUpdateMode.RECORDED,
                0,
                perf_sink,
                cancel,
                null,
                (o, r) => {
                    try { session.git_operations.submodule_init_update.end (r); } catch (GLib.Error e) {}
                    upd_finished = true;
                }
            );
            assert (WatchHelpers.wait_until (() => upd_finished, 15000));
            assert (perf_sink.count >= 2);

            rvm.dispose_vm ();
            services.shutdown ();
            int64 total_ms = (GLib.get_monotonic_time () - t0) / 1000;
            GLib.Test.message ("30-submodule tree build=%.1fms (total=%sms, progress=%d)", tree_ms, total_ms.to_string (), perf_sink.count);
        } finally {
            rm_sm_dir (cfg);
            rb.cleanup ();
        }
    }

    // 4. Selection-screen nesting / add-existing parent + agent worktree submodule init option.
    private static void test_selection_nesting_and_agent_worktree_init () {
        var rb = new RepoBuilder ();
        string cfg = make_sm_cfg ();
        try {
            string r_sub = create_bare_repo_with_commit (rb, "ag-sub", "s.txt", "sub\n", "Sub init");
            string parent = rb.build_empty ();
            rb.write_text (parent, "main.txt", "parent\n");
            rb.git (parent, { "add", "main.txt" });
            rb.git (parent, { "commit", "-m", "Parent init" });
            rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", r_sub, "deps/agsub" });
            rb.git (parent, { "commit", "-m", "Add deps/agsub" });
            rb.git (parent, { "config", "protocol.file.allow", "always" });

            var services = make_sm_services (cfg);
            services.settings.ai_worktree_root = rb.new_dir ("agent-wts");
            services.agents.use_fake_provider = true;
            services.settings.set_provider_enabled ("claude", true);

            // Selection screen: add_existing on submodule registers parent; existing sub entry nests under parent.
            var sel_vm = new RepoSelectionViewModel (services);
            RepoRow? added_row = null;
            string sub_folder = Path.build_filename (parent, "deps/agsub");
            TestAsync.run ((done) => {
                sel_vm.add_existing.begin (sub_folder, (o, r) => {
                    added_row = sel_vm.add_existing.end (r);
                    done ();
                });
            });
            assert (added_row != null);
            assert (PathUtil.canonical_path (added_row.path) == PathUtil.canonical_path (parent));

            // If both parent and submodule are in registry, apply_filter nests submodule underneath parent
            services.registry.add (sub_folder);
            assert (sel_vm.repositories.get_n_items () == 2);
            var r0 = (RepoRow) sel_vm.repositories.get_item (0);
            var r1 = (RepoRow) sel_vm.repositories.get_item (1);
            assert (r0.depth == 0 && !r0.is_submodule);
            assert (r1.depth == 1 && r1.is_submodule);
            assert (PathUtil.canonical_path (r1.path) == PathUtil.canonical_path (sub_folder));
            sel_vm.dispose_vm ();

            // Agent tab initializes submodules inside newly created agent worktree when enabled
            var session = open_sm_repo (services, parent);
            var tab = new AgentRepoTabViewModel (session, services.agents, services.settings);
            assert (tab.has_submodules);
            assert (tab.init_submodules_on_start);
            var draft = tab.create_draft (AgentProviderId.CLAUDE_CODE);
            bool agent_done = false;
            tab.send_or_steer_async.begin (draft, "Check deps/agsub", (o, r) => {
                try { tab.send_or_steer_async.end (r); } catch (GLib.Error e) { error (e.message); }
                agent_done = true;
            });
            assert (WatchHelpers.wait_until (() => agent_done, 10000));
            assert (draft.session.worktree_path != null);
            assert (FileUtils.test (Path.build_filename (draft.session.worktree_path, "deps/agsub/s.txt"), FileTest.IS_REGULAR));

            tab.dispose_vm ();
            services.shutdown ();
        } finally {
            rm_sm_dir (cfg);
            rb.cleanup ();
        }
    }

    // 5. Review probes on real repositories: recursive pull & switch guards (#2), add security (#6), STATUS fast-path (#9).
    private static void test_probes_pull_switch_guard_and_perf () {
        var rb = new RepoBuilder ();
        string cfg = make_sm_cfg ();
        try {
            // Setup upstream nested + libA + libB + parent
            string r_nested = create_bare_repo_with_commit (rb, "p-nested", "n.txt", "n1\n", "nested init");
            string r_a = create_bare_repo_with_commit (rb, "p-libA", "a.txt", "a1\n", "libA init");
            string seed_a = rb.new_dir ("p-seed-a");
            rb.git (seed_a, { "clone", "file://" + r_a, "." });
            rb.git (seed_a, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + r_nested, "nested" });
            rb.git (seed_a, { "commit", "-am", "Add nested" });
            rb.git (seed_a, { "push", "origin", "HEAD" });

            string r_b = create_bare_repo_with_commit (rb, "p-libB", "b.txt", "b1\n", "libB init");
            string seed_b = rb.new_dir ("p-seed-b");
            rb.git (seed_b, { "clone", "file://" + r_b, "." });

            string parent_bare = rb.new_dir ("p-parent.git");
            rb.git (parent_bare, { "init", "--bare" });
            string build_p = rb.build_empty ();
            rb.write_text (build_p, "root.txt", "root1\n");
            rb.git (build_p, { "add", "root.txt" });
            rb.git (build_p, { "commit", "-m", "Root init" });
            string def_br = rb.git (build_p, { "symbolic-ref", "--short", "HEAD" }).strip ();
            rb.git (build_p, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + r_a, "libA" });
            rb.git (build_p, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + r_b, "libB" });
            rb.git (build_p, { "commit", "-am", "Add libA and libB" });
            rb.git (build_p, { "remote", "add", "origin", "file://" + parent_bare });
            rb.git (build_p, { "push", "-u", "origin", def_br });

            // Create second branch bumping libB
            rb.write_text (seed_b, "b.txt", "b-v2\n");
            rb.git (seed_b, { "commit", "-am", "libB v2" });
            rb.git (seed_b, { "push", "origin", "HEAD" });
            rb.git (build_p, { "checkout", "-b", "bump-b" });
            rb.git (build_p, { "-c", "protocol.file.allow=always", "submodule", "update", "--remote", "libB" });
            rb.git (build_p, { "commit", "-am", "Bump libB" });
            rb.git (build_p, { "push", "-u", "origin", "bump-b" });
            rb.git (build_p, { "checkout", def_br });
            rb.git (parent_bare, { "symbolic-ref", "HEAD", "refs/heads/" + def_br });

            // Clone worktree WITHOUT protocol.file.allow=always first to verify #6 security,
            // plus prepare STATUS-only test (#9).
            string add_test = rb.new_dir ("p-add-sec");
            rb.git (add_test, { "init" });
            rb.write_text (add_test, "README", "sec\n");
            rb.git (add_test, { "add", "README" });
            rb.git (add_test, { "commit", "-m", "init" });

            var services = make_sm_services (cfg);
            var add_sess = open_sm_repo (services, add_test);
            // #6: submodule_add local file:// URL without protocol.file.allow=always MUST clone outer repo,
            // yet fail recursive nested file:// clone instead of leaking protocol.file.allow=always!
            OpOutcome? sec_out = null;
            TestAsync.run ((done) => {
                add_sess.operations.submodule_add.begin ("file://" + r_a, "libA", null, true, false, (o, r) => {
                    sec_out = add_sess.operations.submodule_add.end (r);
                    done ();
                });
            });
            assert (sec_out != null && !sec_out.ok);
            assert (FileUtils.test (Path.build_filename (add_test, "libA/a.txt"), FileTest.IS_REGULAR));
            assert (!FileUtils.test (Path.build_filename (add_test, "libA/nested/n.txt"), FileTest.IS_REGULAR));

            // Clone working tree with file:// enabled for pull & switch guard probes (Finding #2)
            string work = rb.new_dir ("p-work");
            rb.git (rb.root_tmp, { "-c", "protocol.file.allow=always", "clone", "file://" + parent_bare, work });
            rb.git (work, { "-c", "protocol.file.allow=always", "submodule", "update", "--init", "--recursive" });
            rb.git (work, { "config", "protocol.file.allow", "always" });

            // Advance origin/def_br upstream moving libB's pointer
            rb.git (build_p, { "merge", "--ff-only", "bump-b" });
            rb.git (build_p, { "push", "origin", def_br });

            // Rewind libA intentionally on purpose (should NOT be touched by pull!), and put a detached commit on libB!
            rb.git (Path.build_filename (work, "libA"), { "checkout", "--detach", "HEAD~1" });
            string lib_a_before = rb.git (Path.build_filename (work, "libA"), { "rev-parse", "HEAD" }).strip ();
            rb.write_text (Path.build_filename (work, "libB"), "local.txt", "detached commit\n");
            rb.git (Path.build_filename (work, "libB"), { "add", "local.txt" });
            rb.git (Path.build_filename (work, "libB"), { "commit", "-m", "Detached local work on libB" });
            string lib_b_local = rb.git (Path.build_filename (work, "libB"), { "rev-parse", "HEAD" }).strip ();

            var session = open_sm_repo (services, work);
            var cli = (CliBackend) services.raw_backend;

            // #9: Parent file edit + STATUS-only refresh MUST NOT call CliBackend.submodules (), while updating flags!
            rb.write_text (work, "root.txt", "root-edited\n");
            int reads_before = cli.submodule_read_count;
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
            });
            assert (cli.submodule_read_count == reads_before);
            // Revert parent edit; dirty libA worktree + STATUS refresh updates libA.flags without backend.submodules ()!
            rb.git (work, { "checkout", "--", "root.txt" });
            rb.write_text (Path.build_filename (work, "libA"), "a.txt", "dirty-a\n");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
            });
            assert (cli.submodule_read_count == reads_before);
            SubmoduleInfo? a_after_st = null;
            foreach (var sm in session.submodules) {
                if (sm.path == "libA") a_after_st = sm;
            }
            assert (a_after_st != null && a_after_st.dirty);
            rb.git (Path.build_filename (work, "libA"), { "checkout", "--", "a.txt" });

            // #2a: Recursive pull guard detects libB detached commit, keeps libB on detached commit when guarded,
            // and leaves user-moved libA untouched!
            var pre_rec = SubmoduleCommands.snapshot_recorded_oids (session);
            TestAsync.run ((done) => {
                var pull_req = new PullRequest () {
                    remote = "origin",
                    branch = def_br,
                    mode = PullMode.MERGE,
                    recurse_submodules = true
                };
                session.operations.pull.begin (pull_req, false, true, (o, r) => {
                    assert (session.operations.pull.end (r).ok);
                    done ();
                });
            });
            // Detached local commit in libB was NOT stranded by pull!
            assert (rb.git (Path.build_filename (work, "libB"), { "rev-parse", "HEAD" }).strip () == lib_b_local);
            string[] pull_changed = SubmoduleCommands.changed_submodules_after_pull (session, pre_rec);
            assert ("libB" in pull_changed);
            assert (!("libA" in pull_changed));
            assert (rb.git (Path.build_filename (work, "libA"), { "rev-parse", "HEAD" }).strip () == lib_a_before);
            SubmoduleGuardPlan? pull_gp = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.plan_guard.begin (session, SubmoduleGuardActionKind.SWITCH_OR_PULL, pull_changed, (o, r) => {
                    pull_gp = SubmoduleCommands.plan_guard.end (r);
                    done ();
                });
            });
            assert (pull_gp != null && pull_gp.has_risk && pull_gp.risks.size == 1 && pull_gp.risks.get (0).path == "libB");

            // #2b: Switching with submodule.recurse=true triggers plan_recursive_switch_guard BEFORE switch_to!
            rb.git (work, { "reset", "--hard", "origin/" + def_br + "~1" });
            rb.git (work, { "config", "submodule.recurse", "true" });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            assert (SubmoduleCommands.is_recursive_switch_active (session));
            SubmoduleGuardPlan? sw_gp = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.plan_recursive_switch_guard.begin (session, new SwitchTarget.remote ("origin/bump-b", "bump-b"), (o, r) => {
                    sw_gp = SubmoduleCommands.plan_recursive_switch_guard.end (r);
                    done ();
                });
            });
            assert (sw_gp != null && sw_gp.has_risk && sw_gp.risks.get (0).path == "libB" && sw_gp.risks.get (0).has_detached_commits);

            // Git-flow finish switches with the same guard: it stops before switching, keeps HEAD
            // and the saved state so the finish can be resumed.
            rb.git (work, { "branch", "bump-b", "origin/bump-b" });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            var gf_state = new GitFlowFinishState () {
                kind = GitFlowKind.FEATURE,
                branch = def_br,
                short_name = def_br,
                develop = "bump-b"
            };
            gf_state.steps.add ("merge_develop");
            GitFlowFinishResult? gf_res = null;
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (session, gf_state, (o, r) => {
                    gf_res = GitFlowCommands.finish_branch.end (r);
                    done ();
                });
            });
            assert (gf_res != null && gf_res.status == GitFlowFinishStatus.FAILED && "libB" in gf_res.message);
            assert (rb.git (work, { "symbolic-ref", "--short", "HEAD" }).strip () == def_br);
            assert (rb.git (Path.build_filename (work, "libB"), { "rev-parse", "HEAD" }).strip () == lib_b_local);
            assert (GitFlowFinishState.load (session) != null);
            GitFlowFinishState.clear (session);
            rb.git (work, { "config", "--unset", "submodule.recurse" });

            // Unattended post-pull update (Sync, Pull dialog view model): a risky submodule is left
            // alone; once its work is on a branch, the same call moves it to the new pointer.
            rb.git (work, { "merge", "--ff-only", "origin/" + def_br });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            OpOutcome? un_out = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.update_after_pull_unattended.begin (session, pre_rec, (o, r) => {
                    un_out = SubmoduleCommands.update_after_pull_unattended.end (r);
                    done ();
                });
            });
            assert (un_out == null);
            assert (rb.git (Path.build_filename (work, "libB"), { "rev-parse", "HEAD" }).strip () == lib_b_local);
            rb.git (Path.build_filename (work, "libB"), { "branch", "keep-local" });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });
            TestAsync.run ((done) => {
                SubmoduleCommands.update_after_pull_unattended.begin (session, pre_rec, (o, r) => {
                    un_out = SubmoduleCommands.update_after_pull_unattended.end (r);
                    done ();
                });
            });
            assert (un_out != null && un_out.ok);
            string b_recorded = rb.git (work, { "rev-parse", "HEAD:libB" }).strip ();
            assert (rb.git (Path.build_filename (work, "libB"), { "rev-parse", "HEAD" }).strip () == b_recorded);
            assert (rb.git (Path.build_filename (work, "libA"), { "rev-parse", "HEAD" }).strip () == lib_a_before);

            services.shutdown ();
        } finally {
            rm_sm_dir (cfg);
            rb.cleanup ();
        }
    }

    // Submodule with an embedded .git directory (not absorbed): the work-tree monitor skips
    // nested repositories, so the watcher must watch `<path>/.git` itself.
    private static void test_embedded_git_submodule_watcher () {
        var rb = new RepoBuilder ();
        string cfg = make_sm_cfg ();
        try {
            string r_sub = create_bare_repo_with_commit (rb, "emb-sub", "e.txt", "e1\n", "Initial e");
            string work = rb.build_empty ();
            rb.write_text (work, "root.txt", "root\n");
            rb.git (work, { "add", "root.txt" });
            rb.git (work, { "commit", "-m", "root" });
            // Clone in place, then register: git keeps the embedded .git directory.
            rb.git (work, { "-c", "protocol.file.allow=always", "clone", r_sub, "emb" });
            rb.git (work, { "-c", "protocol.file.allow=always", "submodule", "add", r_sub, "emb" });
            rb.git (work, { "commit", "-m", "add emb" });
            assert (FileUtils.test (Path.build_filename (work, "emb/.git"), FileTest.IS_DIR));

            var services = make_sm_services (cfg);
            var session = open_sm_repo (services, work);
            wait_sm ("submodules loaded", () => session.submodules != null && session.submodules.size == 1, 5000);
            assert (session.submodules.get (0).has_embedded_git_dir);

            var watcher = session.get_watcher ();
            assert (watcher != null);
            assert (watcher.classify_git_file (
                GLib.File.new_for_path (Path.build_filename (work, "emb/.git/HEAD"))
            ) == RefreshScope.SUBMODULES);
            assert (watcher.classify_git_file (
                GLib.File.new_for_path (Path.build_filename (work, "emb/.git/index"))
            ) == (RefreshScope.SUBMODULES | RefreshScope.STATUS));
            assert (watcher.classify_git_file (
                GLib.File.new_for_path (Path.build_filename (work, "emb/.git/objects/ab/cd"))
            ) == RefreshScope.NONE);

            // Terminal commit inside the embedded repo -> session re-reads the submodule tree.
            string emb = Path.build_filename (work, "emb");
            rb.write_text (emb, "e.txt", "e2\n");
            rb.git (emb, { "commit", "-am", "Embedded commit" });
            string expected = rb.git (emb, { "rev-parse", "HEAD" }).strip ();
            wait_sm ("embedded submodule commit picked up", () => {
                if (session.submodules == null || session.submodules.size != 1) {
                    return false;
                }
                var sm = session.submodules.get (0);
                return sm.head_oid != null && ((Oid) sm.head_oid).hex == expected
                    && sm.state == SubmoduleState.OUT_OF_DATE;
            }, 8000);

            services.shutdown ();
        } finally {
            rm_sm_dir (cfg);
            rb.cleanup ();
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Gtk.init ();
        Test.add_func ("/submodule_workflow/bsp_end_to_end", test_bsp_end_to_end_workflow);
        Test.add_func ("/submodule_workflow/watcher_terminal_updates", test_watcher_terminal_updates);
        Test.add_func ("/submodule_workflow/30_submodules_perf_and_cancel", test_30_submodules_perf_and_cancel);
        Test.add_func ("/submodule_workflow/selection_nesting_and_agent_worktree_init", test_selection_nesting_and_agent_worktree_init);
        Test.add_func ("/submodule_workflow/probes_pull_switch_guard_and_perf", test_probes_pull_switch_guard_and_perf);
        Test.add_func ("/submodule_workflow/embedded_git_submodule_watcher", test_embedded_git_submodule_watcher);
        return Test.run ();
    }
}
