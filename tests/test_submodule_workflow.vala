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
    private class BspEndToEndFixture : GLib.Object {
        public int completed_steps = 0;
        public string build_parent;
        public string c_det;
        public string cfg;
        public Gtk.Window? log_win;
        public Navigator nav;
        public AppServices? orig_srv;
        public string r_extra;
        public RepoBuilder rb;
        public RepoTreeRow? row_a;
        public RepoTreeRow? row_b;
        public RepoTreeRow? row_core;
        public RepositoriesPanelViewModel? rvm;
        public string seed_b;
        public string seed_core;
        public AppServices services;
        public RepositorySession session;
        public string work;
        public MainWindowView? wt_view;
        public Gtk.Window? wt_win;

        public BspEndToEndFixture () {
            rb = new RepoBuilder ();
            cfg = make_sm_cfg ();
        }

        public void cleanup () {
            rm_sm_dir (cfg);
            rb.cleanup ();
        }
    }

    private static BspEndToEndFixture? _bsp_fx = null;

    private static bool bsp_step_ready (int step) {
        if (step == 1) {
            if (_bsp_fx == null) {
                _bsp_fx = new BspEndToEndFixture ();
            }
            return true;
        }
        if (_bsp_fx == null || _bsp_fx.completed_steps != step - 1) {
            Test.skip ("needs the earlier steps of this suite; run the whole executable");
            return false;
        }
        return true;
    }

    private static void test_bsp_setup_upstreams_and_open_windows () {
        if (!bsp_step_ready (1)) return;
        var fx = _bsp_fx;
            // Create bare upstream remotes for nested + 6 direct submodules + parent
            string r_nested = create_bare_repo_with_commit (fx.rb, "third-party", "tp.txt", "v2.8.0\n", "Third-party 2.8.0");
            string seed_tp = fx.rb.new_dir ("seed-tp");
            fx.rb.git (seed_tp, { "clone", r_nested, "." });
            fx.rb.git (seed_tp, { "tag", "v2.8.0" });
            fx.rb.git (seed_tp, { "push", "--tags" });

            string r_core = create_bare_repo_with_commit (fx.rb, "core", "core.txt", "core\n", "Core init");
            fx.seed_core = fx.rb.new_dir ("seed-core");
            fx.rb.git (fx.seed_core, { "-c", "protocol.file.allow=always", "clone", r_core, "." });
            fx.rb.git (fx.seed_core, { "checkout", "-b", "develop" });
            fx.rb.git (fx.seed_core, { "-c", "protocol.file.allow=always", "submodule", "add", r_nested, "third-party" });
            fx.rb.git (fx.seed_core, { "-C", "third-party", "checkout", "v2.8.0" });
            fx.rb.git (fx.seed_core, { "commit", "-am", "Add nested third-party at v2.8.0" });
            fx.rb.git (fx.seed_core, { "push", "-u", "origin", "develop" });
            string r_core_head = fx.rb.git (fx.seed_core, { "rev-parse", "develop" }).strip ();
            // Advance one more commit for v2 pointer bump later
            fx.rb.write_text (fx.seed_core, "core2.txt", "core v2\n");
            fx.rb.git (fx.seed_core, { "add", "core2.txt" });
            fx.rb.git (fx.seed_core, { "commit", "-m", "Core v2" });
            fx.rb.git (fx.seed_core, { "push", "origin", "develop" });

            string r_a = create_bare_repo_with_commit (fx.rb, "libA", "a.txt", "a1\n", "libA initial");
            string seed_a = fx.rb.new_dir ("seed-a");
            fx.rb.git (seed_a, { "clone", r_a, "." });
            fx.rb.git (seed_a, { "checkout", "-b", "develop" });
            fx.rb.write_text (seed_a, "a.txt", "a-dev\n");
            fx.rb.git (seed_a, { "commit", "-am", "libA develop" });
            fx.rb.git (seed_a, { "push", "-u", "origin", "develop" });

            string r_b = create_bare_repo_with_commit (fx.rb, "libB", "b.txt", "b1\n", "libB initial");
            fx.seed_b = fx.rb.new_dir ("seed-b");
            fx.rb.git (fx.seed_b, { "clone", r_b, "." });
            fx.rb.git (fx.seed_b, { "checkout", "-b", "scarthgap" });
            fx.rb.write_text (fx.seed_b, "b.txt", "b-scarthgap\n");
            fx.rb.git (fx.seed_b, { "commit", "-am", "libB scarthgap" });
            fx.rb.git (fx.seed_b, { "push", "-u", "origin", "scarthgap" });

            string r_c = create_bare_repo_with_commit (fx.rb, "libC", "c.txt", "c1\n", "libC base");
            string seed_c = fx.rb.new_dir ("seed-c");
            fx.rb.git (seed_c, { "clone", r_c, "." });
            fx.rb.git (seed_c, { "tag", "poky" });
            fx.rb.write_text (seed_c, "c.txt", "c2\n");
            fx.rb.git (seed_c, { "commit", "-am", "libC detached step" });
            fx.c_det = fx.rb.git (seed_c, { "rev-parse", "HEAD" }).strip ();
            fx.rb.write_text (seed_c, "c.txt", "c3\n");
            fx.rb.git (seed_c, { "commit", "-am", "libC tip beyond detached" });
            fx.rb.git (seed_c, { "push", "origin", "--all" });
            fx.rb.git (seed_c, { "push", "origin", "--tags" });

            string r_d = create_bare_repo_with_commit (fx.rb, "libD", "d.txt", "d1\n", "libD initial");
            string r_e = create_bare_repo_with_commit (fx.rb, "libE", "e.txt", "e1\n", "libE initial");
            fx.r_extra = create_bare_repo_with_commit (fx.rb, "libExtra", "x.txt", "x1\n", "libExtra initial");

            // Assemble parent BSP repo and push to parent.git bare remote
            string parent_bare = fx.rb.new_dir ("parent.git");
            fx.rb.git (parent_bare, { "init", "--bare" });
            fx.build_parent = fx.rb.build_empty ();
            fx.rb.write_text (fx.build_parent, "README.md", "BSP root\n");
            fx.rb.git (fx.build_parent, { "add", "README.md" });
            fx.rb.git (fx.build_parent, { "commit", "-m", "Root init" });
            string def_br = fx.rb.git (fx.build_parent, { "symbolic-ref", "--short", "HEAD" }).strip ();

            fx.rb.git (fx.build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", "-b", "develop", r_a, "mods/libA" });
            fx.rb.git (fx.build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", "-b", "scarthgap", r_b, "mods/libB" });
            fx.rb.git (fx.build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", r_c, "mods/libC" });
            fx.rb.git (fx.build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", r_d, "mods/libD" });
            fx.rb.git (fx.build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", r_e, "mods/libE" });
            fx.rb.git (fx.build_parent, { "-c", "protocol.file.allow=always", "submodule", "add", "-b", "develop", r_core, "mods/core" });
            fx.rb.git (fx.build_parent, { "-C", "mods/core", "checkout", r_core_head });
            fx.rb.git (fx.build_parent, { "-C", "mods/libC", "checkout", fx.c_det });
            fx.rb.git (fx.build_parent, { "commit", "-am", "Add 6 BSP submodules" });
            fx.rb.git (fx.build_parent, { "remote", "add", "origin", "file://" + parent_bare });
            fx.rb.git (fx.build_parent, { "push", "-u", "origin", def_br });

            // Create release-v2 branch advancing mods/core and mods/libB
            fx.rb.write_text (fx.seed_b, "b.txt", "b-v2\n");
            fx.rb.git (fx.seed_b, { "commit", "-am", "libB v2" });
            fx.rb.git (fx.seed_b, { "push", "origin", "scarthgap" });
            fx.rb.git (fx.build_parent, { "checkout", "-b", "release-v2" });
            fx.rb.git (fx.build_parent, { "-c", "protocol.file.allow=always", "submodule", "update", "--remote", "mods/core", "mods/libB" });
            fx.rb.git (fx.build_parent, { "commit", "-am", "Bump core + libB for release-v2" });
            fx.rb.git (fx.build_parent, { "push", "-u", "origin", "release-v2" });
            fx.rb.git (fx.build_parent, { "checkout", def_br });
            fx.rb.git (parent_bare, { "symbolic-ref", "HEAD", "refs/heads/" + def_br });

            // Clone fresh working copy keeping mods/libD uninitialised initially!
            fx.work = fx.rb.new_dir ("bsp-work");
            fx.rb.git (fx.rb.root_tmp, { "-c", "protocol.file.allow=always", "clone", "file://" + parent_bare, fx.work });
            // Initialise 5 submodules + nested, leave mods/libD uninitialised
            fx.rb.git (fx.work, { "-c", "protocol.file.allow=always", "submodule", "update", "--init", "--recursive",
                            "mods/libA", "mods/libB", "mods/libC", "mods/libE", "mods/core" });
            // Allow file:// in worktree repo config for in-app operations
            fx.rb.git (fx.work, { "config", "protocol.file.allow", "always" });
            // Match labels requested in Exit Criterion 1:
            fx.rb.git (Path.build_filename (fx.work, "mods/libA"), { "checkout", "develop" });
            fx.rb.git (Path.build_filename (fx.work, "mods/core"), { "checkout", "develop" });
            fx.rb.git (Path.build_filename (fx.work, "mods/libB"), { "checkout", "origin/scarthgap" });
            fx.rb.git (Path.build_filename (fx.work, "mods/libC"), { "checkout", fx.c_det });

            // Open parent in Log + Working Tree windows
            fx.services = make_sm_services (fx.cfg);
            fx.services.registry.add (fx.work);
            fx.session = open_sm_repo (fx.services, fx.work);
            var app = make_sm_app ();
            fx.nav = Navigator.get_default ();
            fx.orig_srv = fx.nav.services;
            fx.nav.services = fx.services;

            try {
                fx.log_win = fx.nav.build_window_for ("log_window", app, new ViewContext (fx.services, fx.session, false));
                fx.wt_win = fx.nav.build_window_for ("working_tree_window", app, new ViewContext (fx.services, fx.session, false));
            } catch (GLib.Error e) {
                error (e.message);
            }
            fx.log_win.present ();
            var log_view = View.for_window (fx.log_win) as MainWindowView;
            assert (log_view != null && log_view.repositories_vm != null);

            fx.wt_win.present ();
            fx.wt_view = View.for_window (fx.wt_win) as MainWindowView;
            assert (fx.wt_view != null);
            drain_sm (150);

            fx.rvm = log_view.repositories_vm;
            wait_sm ("repo tree populated", () => fx.rvm.find_submodule_row ("mods/libD") != null);

        fx_done_bsp (fx, 1);
    }

    private static void test_bsp_tree_labels () {
        if (!bsp_step_ready (2)) return;
        var fx = _bsp_fx;
            // Check tree labels (branch develop, tag v2.8.0, remote origin/scarthgap, detached describe, uninitialised)
            fx.row_a = fx.rvm.find_submodule_row ("mods/libA");
            fx.row_b = fx.rvm.find_submodule_row ("mods/libB");
            fx.row_core = fx.rvm.find_submodule_row ("mods/core");
            var row_tp = fx.rvm.find_submodule_row ("mods/core/third-party");
            var row_c = fx.rvm.find_submodule_row ("mods/libC");
            var row_d = fx.rvm.find_submodule_row ("mods/libD");
            assert (fx.row_a != null && fx.row_a.label == "develop");
            assert (fx.row_b != null && fx.row_b.label == "origin/scarthgap");
            assert (fx.row_core != null && fx.row_core.label == "develop");
            assert (row_tp != null && "v2.8.0" in row_tp.label);
            assert (row_c != null && "poky" in row_c.label);
            assert (row_d != null && row_d.uninitialised);

        fx_done_bsp (fx, 2);
    }

    private static void test_bsp_dirty_submodule_clears_on_commit () {
        if (!bsp_step_ready (3)) return;
        var fx = _bsp_fx;
            // Dirty submodule makes submodule + parent bold, clears on commit
            fx.rb.write_text (Path.build_filename (fx.work, "mods/libA"), "a.txt", "edited-in-libA\n");
            TestAsync.run ((done) => {
                fx.session.refresh_now.begin (RefreshScope.ALL, (o, r) => { fx.session.refresh_now.end (r); done (); });
            });
            wait_sm ("bold dirty submodule and parent", () => {
                var ra = fx.rvm.find_submodule_row ("mods/libA");
                var pr = fx.rvm.find_row ("repo:" + PathUtil.canonical_path (fx.work));
                return ra != null && ra.bold && pr != null && pr.bold;
            });
            fx.rb.git (Path.build_filename (fx.work, "mods/libA"), { "commit", "-am", "Commit inside libA" });
            TestAsync.run ((done) => {
                fx.session.refresh_now.begin (RefreshScope.ALL, (o, r) => { fx.session.refresh_now.end (r); done (); });
            });
            wait_sm ("libA no longer bold after commit", () => {
                var ra = fx.rvm.find_submodule_row ("mods/libA");
                return ra != null && !ra.bold;
            });

        fx_done_bsp (fx, 3);
    }

    private static void test_bsp_initialise_and_update_pointers () {
        if (!bsp_step_ready (4)) return;
        var fx = _bsp_fx;
            // Revert libA, libB, and mods/core pointers to recorded so parent is clean, deinit nested child too,
            // verify uninitialised notice (#8), then Initialise all via SubmoduleCommands (#1)
            string a_rec = ((Oid) fx.row_a.recorded_oid).hex;
            string b_rec = ((Oid) fx.row_b.recorded_oid).hex;
            string core_rec = ((Oid) fx.row_core.recorded_oid).hex;
            fx.rb.git (Path.build_filename (fx.work, "mods/libA"), { "checkout", a_rec });
            fx.rb.git (Path.build_filename (fx.work, "mods/libB"), { "checkout", b_rec });
            fx.rb.git (Path.build_filename (fx.work, "mods/core"), { "checkout", core_rec });
            fx.rb.git (Path.build_filename (fx.work, "mods/core"), { "submodule", "deinit", "-f", "third-party" });
            TestAsync.run ((done) => {
                fx.session.refresh_now.begin (RefreshScope.ALL, (o, r) => { fx.session.refresh_now.end (r); done (); });
            });
            var uninit_banner = new SubmoduleSyncBannerViewModel (fx.session, fx.services.settings);
            wait_sm ("uninitialised notice visible", () => uninit_banner.visible && uninit_banner.is_uninitialised_notice);
            assert (uninit_banner.action_label == "Initialise");

            // Initialise all via UI command path -> must be recursive (initialises nested third-party too!)
            TestAsync.run ((done) => {
                SubmoduleCommands.run_init_update.begin (fx.session, null, true, true, SubmoduleUpdateMode.RECORDED, (o, r) => {
                    assert (SubmoduleCommands.run_init_update.end (r).ok);
                    done ();
                });
            });
            wait_sm ("mods/libD and nested third-party initialised", () => {
                var rd = fx.rvm.find_submodule_row ("mods/libD");
                var rtp = fx.rvm.find_submodule_row ("mods/core/third-party");
                return rd != null && !rd.uninitialised && rtp != null && !rtp.uninitialised && !uninit_banner.visible;
            });
            uninit_banner.dispose_vm ();

            // SubmoduleChangeViewModel.init_submodule (Finding #3) works on uninitialised submodule
            fx.rb.git (fx.work, { "submodule", "deinit", "-f", "mods/libD" });
            TestAsync.run ((done) => {
                fx.session.refresh_now.begin (RefreshScope.ALL, (o, r) => { fx.session.refresh_now.end (r); done (); });
            });
            var card_init_vm = new SubmoduleChangeViewModel (fx.session, "mods/libD", true, false);
            TestAsync.run ((done) => {
                card_init_vm.init_submodule.begin ((o, r) => {
                    assert (card_init_vm.init_submodule.end (r).ok);
                    done ();
                });
            });
            assert (FileUtils.test (Path.build_filename (fx.work, "mods/libD/.git"), FileTest.EXISTS));

            // "Update to remote branch" driven through SubmoduleCommands (Finding #1)
            fx.rb.write_text (fx.seed_b, "b.txt", "b-remote-tip\n");
            fx.rb.git (fx.seed_b, { "commit", "-am", "libB remote tip" });
            fx.rb.git (fx.seed_b, { "push", "origin", "scarthgap" });
            string b_remote_tip = fx.rb.git (fx.seed_b, { "rev-parse", "scarthgap" }).strip ();
            TestAsync.run ((done) => {
                SubmoduleCommands.run_init_update.begin (
                    fx.session, { "mods/libB" }, true, true, SubmoduleUpdateMode.REMOTE_CHECKOUT,
                    (o, r) => {
                        assert (SubmoduleCommands.run_init_update.end (r).ok);
                        done ();
                    }
                );
            });
            assert (fx.rb.git (Path.build_filename (fx.work, "mods/libB"), { "rev-parse", "HEAD" }).strip () == b_remote_tip);
            // Parent sees "new commits"; test staging + staged discard (#10) back to HEAD recorded OID!
            TestAsync.run ((done) => {
                var st_paths = new Gee.ArrayList<string> ();
                st_paths.add ("mods/libB");
                fx.session.operations.stage.begin (st_paths, (o, r) => {
                    assert (fx.session.operations.stage.end (r).ok);
                    done ();
                });
            });
            Oid? discard_target = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.resolve_discard_target_oid.begin (fx.session, "mods/libB", true, (o, r) => {
                    discard_target = SubmoduleCommands.resolve_discard_target_oid.end (r);
                    done ();
                });
            });
            assert (discard_target != null && ((Oid) discard_target).hex != b_remote_tip);
            // Unstage the pointer, then check out the recorded commit (what Discard does).
            TestAsync.run ((done) => {
                var unst = new Gee.ArrayList<string> ();
                unst.add ("mods/libB");
                fx.session.operations.unstage.begin (unst, (o, r) => {
                    assert (fx.session.operations.unstage.end (r).ok);
                    done ();
                });
            });
            TestAsync.run ((done) => {
                fx.session.refresh_now.begin (RefreshScope.SUBMODULES | RefreshScope.STATUS, (o, r) => {
                    fx.session.refresh_now.end (r);
                    done ();
                });
            });
            TestAsync.run ((done) => {
                SubmoduleCommands.run_init_update.begin (fx.session, { "mods/libB" }, false, true, SubmoduleUpdateMode.RECORDED, (o, r) => {
                    assert (SubmoduleCommands.run_init_update.end (r).ok);
                    done ();
                });
            });
            assert (fx.rb.git (Path.build_filename (fx.work, "mods/libB"), { "rev-parse", "HEAD" }).strip () == ((Oid) discard_target).hex);

        fx_done_bsp (fx, 4);
    }

    private static void test_bsp_detached_work_guard () {
        if (!bsp_step_ready (5)) return;
        var fx = _bsp_fx;
            // Detached-work guard blocks silent discard when detached commit exists in mods/libC
            fx.rb.write_text (Path.build_filename (fx.work, "mods/libC"), "local.txt", "detached commit\n");
            fx.rb.git (Path.build_filename (fx.work, "mods/libC"), { "add", "local.txt" });
            fx.rb.git (Path.build_filename (fx.work, "mods/libC"), { "commit", "-m", "Detached local work" });
            SubmoduleGuardPlan? gp = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.plan_guard.begin (fx.session, SubmoduleGuardActionKind.UPDATE, { "mods/libC" }, (o, r) => {
                    gp = SubmoduleCommands.plan_guard.end (r);
                    done ();
                });
            });
            assert (gp != null && gp.has_risk && gp.risks.get (0).detached_commit_count >= 1);
            // Reset libC back before branch switch test
            fx.rb.git (Path.build_filename (fx.work, "mods/libC"), { "checkout", fx.c_det });

        fx_done_bsp (fx, 5);
    }

    private static void test_bsp_branch_switch_sync_banner () {
        if (!bsp_step_ready (6)) return;
        var fx = _bsp_fx;
            // Switch parent to release-v2 -> SubmoduleSyncBanner shows count == 2 -> guarded Update clears it
            var banner = new SubmoduleSyncBannerViewModel (fx.session, fx.services.settings);
            TestAsync.run ((done) => {
                fx.session.operations.switch_to.begin (new SwitchTarget.remote ("origin/release-v2", "release-v2"), false, false, (o, r) => {
                    var res = fx.session.operations.switch_to.end (r);
                    assert (res.ok);
                    done ();
                });
            });
            wait_sm ("sync banner shows 2 out-of-sync submodules", () => banner.visible && banner.count == 2);
            OpOutcome? upd_out = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.run_init_update.begin (
                    fx.session, banner.out_of_sync_paths (), true, true, SubmoduleUpdateMode.RECORDED,
                    (o, r) => {
                        upd_out = SubmoduleCommands.run_init_update.end (r);
                        done ();
                    }
                );
            });
            assert (upd_out != null && upd_out.ok);
            wait_sm ("sync banner hides after update", () => !banner.visible);
            banner.dispose_vm ();

        fx_done_bsp (fx, 6);
    }

    private static void test_bsp_commit_in_submodule_and_push_warning () {
        if (!bsp_step_ready (7)) return;
        var fx = _bsp_fx;
            // Commit inside mods/libB -> WorkingTree "new commits" + SubmoduleChangeCard -> stage & commit parent + push warning!
            fx.rb.git (Path.build_filename (fx.work, "mods/libB"), { "checkout", "scarthgap" });
            fx.rb.write_text (Path.build_filename (fx.work, "mods/libB"), "b.txt", "local-unpushed-in-libB\n");
            fx.rb.git (Path.build_filename (fx.work, "mods/libB"), { "commit", "-am", "Unpushed libB commit" });
            TestAsync.run ((done) => {
                fx.session.refresh_now.begin (RefreshScope.ALL, (o, r) => { fx.session.refresh_now.end (r); done (); });
            });
            wait_sm ("WorkingTree shows mods/libB new commits", () => {
                var wvm = fx.wt_view.working_tree_vm;
                if (wvm == null) return false;
                for (uint i = 0; i < wvm.unstaged.get_n_items (); i++) {
                    var wr = (WorkingFileRow) wvm.unstaged.get_item (i);
                    if (wr.path == "mods/libB" && wr.is_submodule && "new commits" in wr.state_text) {
                        fx.wt_view.changes_vm.show_working_file (wr);
                        return true;
                    }
                }
                return false;
            });
            wait_sm ("SubmoduleChangeCard populated", () => fx.wt_view.changes_vm.submodule_change != null
                && fx.wt_view.changes_vm.submodule_change.brings_in.get_n_items () >= 1);

            // Stage & commit pointer in parent, then verify push warning detects unpushed submodule commit
            TestAsync.run ((done) => {
                var paths = new Gee.ArrayList<string> ();
                paths.add ("mods/libB");
                fx.session.operations.stage.begin (paths, (o, r) => {
                    assert (fx.session.operations.stage.end (r).ok);
                    var creq = new CommitRequest () { message = "Record unpushed libB" };
                    fx.session.operations.commit.begin (creq, (o2, r2) => {
                        assert (fx.session.operations.commit.end (r2).ok);
                        done ();
                    });
                });
            });
            Gee.List<string>? unpushed_warn = null;
            TestAsync.run ((done) => {
                RemoteCommands.check_unpushed_submodule_pointers.begin (fx.session, null, (o, r) => {
                    unpushed_warn = RemoteCommands.check_unpushed_submodule_pointers.end (r);
                    done ();
                });
            });
            assert (unpushed_warn != null && unpushed_warn.size == 1 && "mods/libB" in unpushed_warn.get (0));
            // Push libB upstream -> warning clears!
            fx.rb.git (Path.build_filename (fx.work, "mods/libB"), { "push", "origin", "scarthgap" });
            TestAsync.run ((done) => {
                RemoteCommands.check_unpushed_submodule_pointers.begin (fx.session, null, (o, r) => {
                    unpushed_warn = RemoteCommands.check_unpushed_submodule_pointers.end (r);
                    done ();
                });
            });
            assert (unpushed_warn != null && unpushed_warn.size == 0);

        fx_done_bsp (fx, 7);
    }

    private static void test_bsp_add_and_remove_submodule () {
        if (!bsp_step_ready (8)) return;
        var fx = _bsp_fx;
            // AddSubmoduleViewModel + 2-step remove
            var add_vm = new AddSubmoduleViewModel (fx.session);
            add_vm.url = fx.r_extra;
            add_vm.sub_path = "mods/libExtra";
            bool added = false;
            add_vm.add_async.begin ((o, r) => { added = add_vm.add_async.end (r); });
            wait_sm ("submodule added", () => added);
            add_vm.dispose_vm ();
            assert (FileUtils.test (Path.build_filename (fx.work, "mods/libExtra/x.txt"), FileTest.IS_REGULAR));

            TestAsync.run ((done) => {
                var creq = new CommitRequest () { message = "Commit added libExtra" };
                fx.session.operations.commit.begin (creq, (o, r) => {
                    assert (fx.session.operations.commit.end (r).ok);
                    done ();
                });
            });
            SubmoduleRemoveInfo? rm_info = null;
            TestAsync.run ((done) => {
                SubmoduleCommands.inspect_remove.begin (fx.session, "mods/libExtra", (o, r) => {
                    rm_info = SubmoduleCommands.inspect_remove.end (r);
                    done ();
                });
            });
            assert (rm_info != null);
            TestAsync.run ((done) => {
                fx.session.operations.submodule_remove.begin ("mods/libExtra", true, false, (o, r) => {
                    assert (fx.session.operations.submodule_remove.end (r).ok);
                    done ();
                });
            });
            assert (!FileUtils.test (Path.build_filename (fx.work, "mods/libExtra"), FileTest.EXISTS));
            assert (rm_info.modules_dir_path != null && FileUtils.test (rm_info.modules_dir_path, FileTest.IS_DIR)); // Kept by step 1!
            TestAsync.run ((done) => {
                SubmoduleCommands.delete_modules_dir.begin (fx.session, rm_info, false, (o, r) => {
                    var del_res = SubmoduleCommands.delete_modules_dir.end (r);
                    if (del_res.needs_permanent_confirm) {
                        assert (FileUtils.test (rm_info.modules_dir_path, FileTest.IS_DIR));
                        SubmoduleCommands.delete_modules_dir.begin (fx.session, rm_info, true, (o2, r2) => {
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

        fx_done_bsp (fx, 8);
    }

    private static void test_bsp_conflict_in_submodule () {
        if (!bsp_step_ready (9)) return;
        var fx = _bsp_fx;
            // Merge conflict in a submodule -> ConflictSolverViewModel -> resolve
            fx.rb.git (fx.work, { "checkout", "-b", "merge-branch" });
            fx.rb.write_text (Path.build_filename (fx.work, "mods/libE"), "e.txt", "e-branch\n");
            fx.rb.git (Path.build_filename (fx.work, "mods/libE"), { "commit", "-am", "libE branch bump" });
            fx.rb.git (fx.work, { "commit", "-am", "Bump libE on merge-branch" });
            string e_branch_hex = fx.rb.git (Path.build_filename (fx.work, "mods/libE"), { "rev-parse", "HEAD" }).strip ();
            fx.rb.git (fx.work, { "checkout", "release-v2" });
            fx.rb.git (fx.work, { "-c", "protocol.file.allow=always", "submodule", "update", "mods/libE" });
            fx.rb.write_text (Path.build_filename (fx.work, "mods/libE"), "e.txt", "e-main\n");
            fx.rb.git (Path.build_filename (fx.work, "mods/libE"), { "commit", "-am", "libE main bump" });
            fx.rb.git (fx.work, { "commit", "-am", "Bump libE on release-v2" });
            fx.rb.git (fx.work, { "merge", "--no-ff", "merge-branch" }, null, null, true);
            TestAsync.run ((done) => {
                fx.session.refresh_now.begin (RefreshScope.ALL, (o, r) => { fx.session.refresh_now.end (r); done (); });
            });
            var cs_vm = new ConflictSolverViewModel (fx.session, fx.services.settings, new FileTarget ("mods/libE"));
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

        fx_done_bsp (fx, 9);
    }

    private static void test_bsp_recursive_pull () {
        if (!bsp_step_ready (10)) return;
        var fx = _bsp_fx;
            // Recursive pull brings new upstream commit from file:// remote + submodule commit
            fx.rb.write_text (fx.seed_core, "core3.txt", "remote pull core\n");
            fx.rb.git (fx.seed_core, { "add", "core3.txt" });
            fx.rb.git (fx.seed_core, { "commit", "-m", "Core upstream update" });
            fx.rb.git (fx.seed_core, { "push", "origin", "develop" });
            fx.rb.git (fx.build_parent, { "checkout", "release-v2" });
            fx.rb.git (fx.build_parent, { "-c", "protocol.file.allow=always", "submodule", "update", "--remote", "mods/core" });
            fx.rb.git (fx.build_parent, { "commit", "-am", "Upstream release-v2 bump" });
            fx.rb.git (fx.build_parent, { "push", "origin", "release-v2" });
            // Reset back to origin/release-v2 before verifying recursive pull brings upstream core3.txt
            fx.rb.git (fx.work, { "merge", "--abort" }, null, null, true);
            fx.rb.git (fx.work, { "reset", "--hard", "origin/release-v2" });
            fx.rb.git (fx.work, { "-c", "protocol.file.allow=always", "submodule", "update", "mods/libE" });
            var pull_req = new PullRequest () {
                remote = "origin",
                branch = "release-v2",
                mode = PullMode.MERGE,
                recurse_submodules = true
            };
            var pre_rec = SubmoduleCommands.snapshot_recorded_oids (fx.session);
            TestAsync.run ((done) => {
                fx.session.operations.pull.begin (pull_req, false, true, (o, r) => {
                    assert (fx.session.operations.pull.end (r).ok);
                    done ();
                });
            });
            string[] post_changed = SubmoduleCommands.changed_submodules_after_pull (fx.session, pre_rec);
            assert ("mods/core" in post_changed);
            TestAsync.run ((done) => {
                SubmoduleCommands.plan_guard.begin (fx.session, SubmoduleGuardActionKind.SWITCH_OR_PULL, post_changed, (o, r) => {
                    var gp_pull = SubmoduleCommands.plan_guard.end (r);
                    assert (!gp_pull.has_risk);
                    SubmoduleCommands.run_init_update.begin (
                        fx.session, post_changed, false, true, SubmoduleUpdateMode.RECORDED,
                        (o2, r2) => {
                            assert (SubmoduleCommands.run_init_update.end (r2).ok);
                            done ();
                        }
                    );
                });
            });
            assert (FileUtils.test (Path.build_filename (fx.work, "mods/core/core3.txt"), FileTest.IS_REGULAR));

            fx.wt_win.close ();
            fx.wt_win.destroy ();
            fx.log_win.close ();
            fx.log_win.destroy ();
            drain_sm ();
            fx.nav.services = fx.orig_srv;
            fx.services.shutdown ();
        fx_done_bsp (fx, 10);
    }

    private static void fx_done_bsp (BspEndToEndFixture fx, int step) {
        fx.completed_steps = step;
        if (step == 10) {
            fx.cleanup ();
            _bsp_fx = null;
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
                log_win = nav.build_window_for ("log_window", app, new ViewContext (services, session, false));
            } catch (GLib.Error e) {
                error (e.message);
            }
            log_win.present ();
            var log_view = View.for_window (log_win) as MainWindowView;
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
            // 10x sanity guard; tight 300 ms budget + settle stall run in tests/test_perf_budgets.vala (/perf/submodules_30_tree_and_settle).
            assert (tree_ms <= 3000.0);
            assert (rvm.find_submodule_row ("grp/mid5/n2") != null);

            drain_sm (150);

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

    // 4. Submodule folders opened on their own are listed + agent worktree submodule init option.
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

            // A submodule folder (or a folder inside it) is recognised; the parent itself is not one.
            string sub_folder = Path.build_filename (parent, "deps/agsub");
            string sub_canon = PathUtil.canonical_path (sub_folder);
            GLib.DirUtils.create_with_parents (Path.build_filename (sub_folder, "inner"), 0755);
            assert (RepositoryIntake.enclosing_submodule_root (sub_folder) == sub_canon);
            assert (RepositoryIntake.enclosing_submodule_root (Path.build_filename (sub_folder, "inner")) == sub_canon);
            assert (RepositoryIntake.enclosing_submodule_root (parent) == null);

            // Reached from its parent, a submodule is not listed, and a stray entry is dropped.
            var services_list = make_sm_services (cfg);
            services_list.registry.add (sub_folder);
            open_sm_repo (services_list, sub_folder);
            assert (services_list.registry.find_by_path (sub_folder) == null);

            // Added on its own (Repository → Open…), it stays listed and is touched on open.
            var own = services_list.registry.add_submodule (sub_folder);
            assert (own.explicit_submodule);
            open_sm_repo (services_list, sub_folder);
            var kept = services_list.registry.find_by_path (sub_folder);
            assert (kept != null && kept.explicit_submodule && kept.last_opened != null);
            assert (services_list.registry.find_by_path (parent) == null);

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
            // The watcher sees the test's own writes too (libA/a.txt is a submodule change, so
            // it asks for SUBMODULES) and, when the STATUS pass runs late, its refresh merges in
            // and reads submodules. Hold it back for the probes, after one pass that lets any
            // refresh already under way finish, and deliver what it saw afterwards.
            session.suspend_watcher ();
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
            });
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
            session.resume_watcher (RefreshScope.NONE);
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
            });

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
        Test.add_func ("/submodule_workflow/bsp/setup_upstreams_and_open_windows", test_bsp_setup_upstreams_and_open_windows);
        Test.add_func ("/submodule_workflow/bsp/tree_labels", test_bsp_tree_labels);
        Test.add_func ("/submodule_workflow/bsp/dirty_submodule_clears_on_commit", test_bsp_dirty_submodule_clears_on_commit);
        Test.add_func ("/submodule_workflow/bsp/initialise_and_update_pointers", test_bsp_initialise_and_update_pointers);
        Test.add_func ("/submodule_workflow/bsp/detached_work_guard", test_bsp_detached_work_guard);
        Test.add_func ("/submodule_workflow/bsp/branch_switch_sync_banner", test_bsp_branch_switch_sync_banner);
        Test.add_func ("/submodule_workflow/bsp/commit_in_submodule_and_push_warning", test_bsp_commit_in_submodule_and_push_warning);
        Test.add_func ("/submodule_workflow/bsp/add_and_remove_submodule", test_bsp_add_and_remove_submodule);
        Test.add_func ("/submodule_workflow/bsp/conflict_in_submodule", test_bsp_conflict_in_submodule);
        Test.add_func ("/submodule_workflow/bsp/recursive_pull", test_bsp_recursive_pull);
        Test.add_func ("/submodule_workflow/watcher_terminal_updates", test_watcher_terminal_updates);
        Test.add_func ("/submodule_workflow/30_submodules_perf_and_cancel", test_30_submodules_perf_and_cancel);
        Test.add_func ("/submodule_workflow/selection_nesting_and_agent_worktree_init", test_selection_nesting_and_agent_worktree_init);
        Test.add_func ("/submodule_workflow/probes_pull_switch_guard_and_perf", test_probes_pull_switch_guard_and_perf);
        Test.add_func ("/submodule_workflow/embedded_git_submodule_watcher", test_embedded_git_submodule_watcher);
        int rc = Test.run ();
        if (_bsp_fx != null) {
            _bsp_fx.cleanup ();
            _bsp_fx = null;
        }
        return rc;
    }
}
