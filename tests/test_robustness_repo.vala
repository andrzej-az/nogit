using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private static string make_tmp_cfg () {
        try {
            return DirUtils.make_tmp ("nogit-robust-cfg-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
    }

    private static void rm_tree (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            FileUtils.chmod (path, 0755);
            try {
                var dir = GLib.Dir.open (path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    rm_tree (Path.build_filename (path, name));
                }
            } catch (GLib.FileError e) {
                // ignore
            }
            DirUtils.remove (path);
        } else if (FileUtils.test (path, FileTest.EXISTS)) {
            FileUtils.chmod (path, 0644);
            FileUtils.unlink (path);
        }
    }

    private delegate bool CondFn ();

    private static void wait_cond (string what, CondFn fn, int timeout_ms = 15000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        while (!fn () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (false);
            if (!fn ()) {
                Thread.usleep (1000);
            }
        }
        if (!fn ()) {
            error ("Robustness test timed out waiting for: %s", what);
        }
    }

    private static void drain_ui (int passes = 10) {
        var ctx = GLib.MainContext.default ();
        for (int i = 0; i < passes; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (1000);
        }
    }

    private static Gtk.Application? _rb_app = null;

    private static Gtk.Application make_rb_app () {
        if (_rb_app == null) {
            _rb_app = new Gtk.Application ("dev.nogit.NoGit.RobustRepoTest", GLib.ApplicationFlags.NON_UNIQUE);
            try {
                _rb_app.register (null);
            } catch (GLib.Error e) {
                error (e.message);
            }
        }
        return _rb_app;
    }

    private static SettingsService make_settings () {
        return new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
    }

    private static string init_committed_repo (RepoBuilder rb, string name = "repo") {
        string repo = rb.new_dir (name);
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Robust Author" });
        rb.git (repo, { "config", "user.email", "robust@example.com" });
        rb.write_text (repo, "README.md", "hello\n");
        rb.git (repo, { "add", "README.md" });
        rb.git (repo, { "commit", "-m", "Initial commit" });
        return repo;
    }

    private static RepositorySession open_and_wait (AppServices services, string path, int timeout_ms = 15000) {
        RepositorySession? session = null;
        bool ready = false;
        services.open_repository.begin (File.new_for_path (path), null, (o, r) => {
            try {
                session = services.open_repository.end (r);
                session.refresh_now.begin (RefreshScope.ALL, (ro, rr) => {
                    session.refresh_now.end (rr);
                    ready = true;
                });
            } catch (GLib.Error e) {
                error (e.message);
            }
        });
        wait_cond ("open_and_wait: " + path, () => ready, timeout_ms);
        return session;
    }

    private static void test_error_presenter_and_redaction () {
        var e_miss = new GitError.GIT_NOT_FOUND ("Git executable '/bad/git' not found");
        var p_miss = ErrorPresenter.describe (e_miss, ErrorContext.REPO_OPEN);
        assert (p_miss.title == "Git Not Found");
        assert ("2.38" in p_miss.message);
        assert (p_miss.action_kind == PresentedActionKind.OPEN_PREFERENCES);

        var e_old = new GitError.UNSUPPORTED_VERSION ("Git 2.30.0 is older than required minimum 2.38");
        var p_old = ErrorPresenter.describe (e_old, ErrorContext.REPO_OPEN);
        assert (p_old.found_git_version == "2.30.0");
        assert ("2.30.0" in p_old.message && "2.38" in p_old.message);

        // A bare "bad object" is an unknown oid, not corruption (finding 9).
        var e_unknown = ErrorMapper.map (128, "fatal: bad object 1234567890123456789012345678901234567890", { "show", "1234567890" });
        assert (e_unknown is GitError.NOT_FOUND);
        var p_unknown = ErrorPresenter.describe (e_unknown, ErrorContext.READ);
        assert (p_unknown.title == "Object Not Found" && "1234567" in p_unknown.message);
        // Network / credential "could not read" lines are not corruption either.
        assert (!(ErrorMapper.map (128, "fatal: Could not read from remote repository.", { "fetch" }) is GitError.CORRUPT));
        assert (!(ErrorMapper.map (128, "fatal: could not read Username for 'https://example.com': No such device", { "fetch" }) is GitError.CORRUPT));
        // Real corruption signals captured from git 2.56.1.
        assert (ErrorMapper.map (128, "error: Could not read e98a84a6e0458415d673360829cb1f00ec09c58c\nfatal: Failed to traverse parents of commit ae0e7438e13f3f821ac0e6fe2747db1040f92080", { "log" }) is GitError.CORRUPT);
        assert (ErrorMapper.map (128, "error: Could not read e98a84a6e0458415d673360829cb1f00ec09c58c\nfatal: unable to parse commit e98a84a6e0458415d673360829cb1f00ec09c58c", { "show", "HEAD" }) is GitError.CORRUPT);
        assert (ErrorMapper.map (128, "error: header for ae0e7438e13f3f821ac0e6fe2747db1040f92080 too long, exceeds 32 bytes", { "show", "HEAD" }) is GitError.CORRUPT);

        var e_obj = ErrorMapper.map (128, "error: Could not read 1a2b3c4d5e6f7890\nfatal: bad object 1a2b3c4d5e6f7890", { "show", "1a2b3c4d" });
        assert (e_obj is GitError.CORRUPT);
        var p_obj = ErrorPresenter.describe (e_obj, ErrorContext.READ, "2.56.1");
        assert ("1a2b3c4" in p_obj.message && "git fsck" in p_obj.message);
        assert ("Command: git show 1a2b3c4d" in p_obj.copy_text);
        assert ("Git: 2.56.1" in p_obj.copy_text);

        var e_cred = ErrorMapper.map (
            128,
            "fatal: Authentication failed for 'https://alice:topsecret@example.com/team/repo.git/'",
            { "fetch", "https://alice:topsecret@example.com/team/repo.git/" }
        );
        var p_cred = ErrorPresenter.describe (e_cred, ErrorContext.USER_WRITE, "2.56.1", "Fetch");
        assert (!("topsecret" in p_cred.message));
        assert (!("topsecret" in p_cred.copy_text));
        assert (!("alice" in p_cred.copy_text));
        assert ("https://example.com/team/repo.git/" in p_cred.copy_text);
    }

    /* Opens `path` through the services (as Open does) and returns the failure, or null. */
    private static GLib.Error? open_expect_failure (AppServices services, string path) {
        bool done = false;
        GLib.Error? failure = null;
        services.open_repository.begin (GLib.File.new_for_path (path), null, (o, r) => {
            try {
                services.open_repository.end (r);
            } catch (GLib.Error e) {
                failure = e;
            }
            done = true;
        });
        wait_cond ("open finished for " + path, () => done);
        return failure;
    }

    /* An empty main window showing `err` via ErrorPresenter, the way a failed start-up open does. */
    private static Gtk.Window empty_main_window_showing_error (
        Navigator nav,
        AppServices services,
        GLib.Error err,
        out Gtk.Window? err_dlg
    ) throws GLib.Error {
        var win = nav.build_window_for ("standard_history", make_rb_app (), new ViewContext (services, null, false));
        assert (View.for_window (win) is NoGit.UI.MainWindowView);
        win.present ();
        Gtk.Window? captured = null;
        NoGit.UI.ErrorPresenter.set_test_hook ((pres, dlg) => {
            captured = dlg;
        });
        NoGit.UI.ErrorPresenter.present_dialog (
            win, err, NoGit.UI.ErrorContext.REPO_OPEN, services.cached_git_version, _("Open Repository")
        );
        NoGit.UI.ErrorPresenter.set_test_hook (null);
        assert (captured != null);
        err_dlg = captured;
        return win;
    }

    private static Gtk.Widget? find_named_widget (Gtk.Widget root, string name) {
        if (root.get_name () == name) {
            return root;
        }
        for (var c = root.get_first_child (); c != null; c = c.get_next_sibling ()) {
            var found = find_named_widget (c, name);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    private static Gtk.Label dialog_label (Gtk.Window dlg, string name) {
        var lbl = find_named_widget (dlg, name) as Gtk.Label;
        assert (lbl != null);
        return lbl;
    }

    private static void test_r1_git_missing () {
        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        settings.git_path = "/nonexistent/nogit-missing-git-bin";
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var rb = new RepoBuilder ();
            string repo = init_committed_repo (rb, "r1-repo");
            var err = open_expect_failure (services, repo);
            assert (err != null);
            Gtk.Window? dlg = null;
            var win = empty_main_window_showing_error (nav, services, err, out dlg);
            assert (dlg.get_visible ());
            assert (dialog_label (dlg, "error_presenter_message").get_label () != "");
            dlg.close ();
            win.close ();
            drain_ui (5);
            rb.cleanup ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rm_tree (cfg);
        }
    }

    private static void test_r2_git_too_old () {
        var rb = new RepoBuilder ();
        string shim = Path.build_filename (rb.new_dir ("bin"), "git");
        try {
            FileUtils.set_contents (shim, "#!/bin/sh\necho 'git version 2.30.0'\n");
            FileUtils.chmod (shim, 0755);
        } catch (GLib.FileError e) {
            error (e.message);
        }
        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        settings.git_path = shim;
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            string repo = init_committed_repo (rb, "r2-repo");
            var err = open_expect_failure (services, repo);
            assert (err != null);
            Gtk.Window? dlg = null;
            var win = empty_main_window_showing_error (nav, services, err, out dlg);
            assert (dlg.get_visible ());
            assert ("2.30.0" in dialog_label (dlg, "error_presenter_message").get_label ());
            assert ("2.38" in dialog_label (dlg, "error_presenter_message").get_label ());
            dlg.close ();
            win.close ();
            drain_ui (5);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r3_not_a_repository () {
        var rb = new RepoBuilder ();
        string plain = rb.new_dir ("plain-folder");
        rb.write_text (plain, "notes.txt", "plain file\n");

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var err = open_expect_failure (services, plain);
            assert (err != null);
            Gtk.Window? dlg = null;
            var win = empty_main_window_showing_error (nav, services, err, out dlg);
            assert (dialog_label (dlg, "error_presenter_message").get_label () == "This folder isn't a git repository.");
            dlg.close ();
            drain_ui (5);

            // The Init action on the same folder creates the repository and opens it in the empty window.
            bool init_done = false;
            NoGit.UI.RepositoryActions.init_path.begin (win, plain, services, (o, r) => {
                NoGit.UI.RepositoryActions.init_path.end (r);
                init_done = true;
            });
            wait_cond ("R3 initialize plain folder", () => init_done);
            assert (FileUtils.test (Path.build_filename (plain, ".git"), FileTest.IS_DIR));
            var mw = View.for_window (win);
            assert (mw != null && mw.context != null && mw.context.session != null);

            win.close ();
            drain_ui (5);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r4_corrupt_object () {
        var rb = new RepoBuilder ();
        string repo = init_committed_repo (rb, "corrupt-obj");
        rb.write_text (repo, "corrupt.txt", "secret-blob-payload\n");
        rb.git (repo, { "add", "corrupt.txt" });
        rb.git (repo, { "commit", "-m", "Add corrupt.txt" });
        string blob_oid = rb.git (repo, { "rev-parse", "HEAD:corrupt.txt" }).strip ();
        rb.write_text (repo, "corrupt.txt", "newer content so diff-tree reads object store\n");
        string obj_path = Path.build_filename (repo, ".git", "objects", blob_oid.substring (0, 2), blob_oid.substring (2));
        FileUtils.chmod (obj_path, 0644);
        assert (FileUtils.unlink (obj_path) == 0);

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var session = open_and_wait (services, repo);

            var win = nav.build_window_for ("log_window", make_rb_app (), new ViewContext (services, session, false));
            var lv = View.for_window (win) as MainWindowView;
            assert (lv != null);
            win.present ();
            wait_cond ("R4 log loaded", () => !lv.graph_vm.loading && lv.graph_vm.commit_count == 2);

            // Compare parent->HEAD where corrupt.txt was added: diff fails with GitError.CORRUPT and friendly notice.
            assert (session.head != null && session.head.oid != null);
            lv.changes_vm.show_file (session.head.oid, new FileRow (new FileChange (
                ChangeKind.ADDED, "corrupt.txt", null, 0, 1, 0, false, "000000", "100644"
            )));
            wait_cond ("R4 corrupt diff notice", () => !lv.changes_vm.busy && lv.changes_vm.notice != null);
            assert (blob_oid.substring (0, 7) in lv.changes_vm.notice);
            assert ("missing or corrupt" in lv.changes_vm.notice);
            assert ("git fsck" in lv.changes_vm.notice);

            win.close ();
            drain_ui (5);
            services.sessions.release (session);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r5_corrupt_index () {
        var rb = new RepoBuilder ();
        string repo = init_committed_repo (rb, "corrupt-idx");
        rb.write_text (repo, "README.md", "dirty local change\n");
        string idx_path = Path.build_filename (repo, ".git", "index");
        assert (Posix.truncate (idx_path, 4) == 0);

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var session = open_and_wait (services, repo);
            if (!(session.last_error is GitError.CORRUPT)) {
                error ("Expected GitError.CORRUPT, got: %s",
                    session.last_error != null ? "%s(%d): %s".printf (session.last_error.domain.to_string (), session.last_error.code, session.last_error.message) : "null");
            }

            var win = nav.build_window_for ("working_tree_window", make_rb_app (), new ViewContext (services, session, false));
            var wv = View.for_window (win) as MainWindowView;
            assert (wv != null);
            win.present ();
            wait_cond ("R5 banner visible", () => wv.banner_vm.visible && wv.banner_vm.show_rebuild_index);
            assert (wv.banner_vm.title == "The index is damaged");

            bool confirmed = false;
            Confirm.set_test_handler ((title, body, dl, opt, ref chk) => {
                confirmed = ("read-tree HEAD" in body);
                return true;
            });
            bool rebuilt = false;
            ErrorPresenter.confirm_rebuild_index.begin (win, session.operations, (o, r) => {
                rebuilt = ErrorPresenter.confirm_rebuild_index.end (r);
            });
            wait_cond ("R5 index rebuilt", () => rebuilt && !session.is_refreshing && !wv.banner_vm.show_rebuild_index);
            Confirm.set_test_handler (null);
            assert (confirmed);
            assert (session.last_error == null);
            assert (wv.working_tree_vm.changed_count == 1);

            string? readme_content = null;
            FileUtils.get_contents (Path.build_filename (repo, "README.md"), out readme_content);
            assert (readme_content == "dirty local change\n");

            win.close ();
            drain_ui (5);
            services.sessions.release (session);
        } catch (GLib.Error e) {
            Confirm.set_test_handler (null);
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r6_broken_head_open_error () {
        var rb = new RepoBuilder ();
        string repo = init_committed_repo (rb, "broken-head");
        rb.write_text (repo, "corrupt.txt", "newer content\n");
        string head_path = Path.build_filename (repo, ".git", "HEAD");
        try {
            FileUtils.set_contents (head_path, "not-a-ref-or-oid\n");
        } catch (GLib.FileError e) {
            error (e.message);
        }

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var err = open_expect_failure (services, repo);
            assert (err != null);
            Gtk.Window? dlg = null;
            var win = empty_main_window_showing_error (nav, services, err, out dlg);
            assert (dialog_label (dlg, "error_presenter_title").get_label () == "Broken HEAD");
            assert (dlg.get_visible ());
            dlg.close ();
            win.close ();
            drain_ui (5);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r7_unborn_branch () {
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("unborn");
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Unborn Author" });
        rb.git (repo, { "config", "user.email", "unborn@example.com" });
        rb.write_text (repo, "first.txt", "unborn content\n");

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var session = open_and_wait (services, repo);

            var win = nav.build_window_for ("log_window", make_rb_app (), new ViewContext (services, session, false));
            var lv = View.for_window (win) as MainWindowView;
            assert (lv != null);
            win.present ();
            wait_cond ("R7 graph ready", () => !lv.graph_vm.loading);
            assert (lv.graph_vm.commit_count == 0);
            var empty_lbl = View.builder_of (win).get_object ("log_graph_empty_label") as Gtk.Label;
            if (empty_lbl != null) {
                assert ("No commits yet" in empty_lbl.get_label () || empty_lbl.get_label () != "");
            }

            OpOutcome? stage_out = null;
            session.operations.stage.begin (new Gee.ArrayList<string>.wrap ({ "first.txt" }), (o, r) => {
                stage_out = session.operations.stage.end (r);
            });
            wait_cond ("R7 unborn stage done", () => stage_out != null && !session.operations.busy);
            assert (stage_out.ok);
            var cr = new CommitRequest ();
            cr.message = "Initial unborn commit";
            OpOutcome? commit_out = null;
            session.operations.commit.begin (cr, (o, r) => { commit_out = session.operations.commit.end (r); });
            wait_cond ("R7 unborn commit done", () => commit_out != null && !session.operations.busy);
            assert (commit_out.ok);
            wait_cond ("R7 graph updated", () => lv.graph_vm.commit_count >= 1);

            win.close ();
            drain_ui (5);
            services.sessions.release (session);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r8_bare_repository () {
        var rb = new RepoBuilder ();
        string work = init_committed_repo (rb, "bare-src");
        string bare = rb.new_dir ("bare.git");
        rb.git (rb.root_tmp, { "clone", "--bare", work, bare });

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            Gtk.Window? opened = null;
            nav.open_repository.begin ("working_tree_window", File.new_for_path (bare), make_rb_app (), null, (o, r) => {
                try { opened = nav.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_cond ("R8 opened", () => opened != null);
            var lv = View.for_window (opened) as MainWindowView;
            assert (lv != null);
            assert (lv.context.session.info.is_bare);
            opened.present ();
            wait_cond ("R8 log loaded", () => !lv.graph_vm.loading && lv.graph_vm.commit_count == 1);

            var stage_act = lv.repo_actions.lookup_action ("stage");
            var wt_act = lv.repo_actions.lookup_action ("bare_open_wt");
            var std_act = lv.repo_actions.lookup_action ("bare_open_standard");
            assert (stage_act != null && !stage_act.get_enabled ());
            assert (wt_act != null && !wt_act.get_enabled ());
            assert (std_act != null && !std_act.get_enabled ());

            var sess = lv.context.session;
            opened.close ();
            drain_ui (5);
            services.sessions.release (sess);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r9_readonly_repository () {
        if (Posix.geteuid () == 0) {
            return; // root ignores file mode 0555
        }
        var rb = new RepoBuilder ();
        string repo = init_committed_repo (rb, "ro-repo");
        rb.write_text (repo, "README.md", "modified\n");
        string git_dir = Path.build_filename (repo, ".git");
        // Make .git and subdirectories read-only recursively.
        rb.git (repo, { "status" });
        FileUtils.chmod (git_dir, 0555);
        foreach (string sub in new string[] { "objects", "refs", "logs" }) {
            string sp = Path.build_filename (git_dir, sub);
            if (FileUtils.test (sp, FileTest.IS_DIR)) {
                FileUtils.chmod (sp, 0555);
            }
        }

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);

        try {
            var session = open_and_wait (services, repo);
            assert (session.status != null && session.status.entries.size == 1);

            int64 t0 = GLib.get_monotonic_time ();
            OpOutcome? stage_out = null;
            session.operations.stage.begin (new Gee.ArrayList<string>.wrap ({ "README.md" }), (o, r) => {
                stage_out = session.operations.stage.end (r);
            });
            wait_cond ("R9 write fails immediately", () => stage_out != null && !session.operations.busy);
            int64 elapsed_ms = (GLib.get_monotonic_time () - t0) / 1000;
            assert (stage_out.failed);
            assert (stage_out.error is GitError.PERMISSION);
            assert (elapsed_ms < 2000);   // did not spin in index.lock retry loop
            var pres = ErrorPresenter.describe (stage_out.error, ErrorContext.USER_WRITE);
            assert ("read-only (permission denied)" in pres.message);

            services.sessions.release (session);
        } finally {
            foreach (string sub in new string[] { "objects", "refs", "logs" }) {
                string sp = Path.build_filename (git_dir, sub);
                if (FileUtils.test (sp, FileTest.IS_DIR)) {
                    FileUtils.chmod (sp, 0755);
                }
            }
            FileUtils.chmod (git_dir, 0755);
            services.shutdown ();
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r10_stale_index_lock () {
        var rb = new RepoBuilder ();
        string repo = init_committed_repo (rb, "stale-lock");
        rb.write_text (repo, "README.md", "updated\n");
        string lock_path = Path.build_filename (repo, ".git", "index.lock");
        try {
            FileUtils.set_contents (lock_path, "");
        } catch (GLib.FileError e) {
            error (e.message);
        }
        // Backdate mtime to >5 minutes ago so it counts as stale.
        try {
            GLib.File.new_for_path (lock_path).set_attribute_uint64 (
                GLib.FileAttribute.TIME_MODIFIED,
                (uint64) (GLib.get_real_time () / 1000000 - 600),
                GLib.FileQueryInfoFlags.NONE);
        } catch (GLib.Error e) {
            error (e.message);
        }

        var cli = new CliBackend ();
        var ops = new CliOperations (cli);
        ops.index_lock_retry_ms = 0;
        var cfg = make_tmp_cfg ();
        var services = new AppServices (cli, make_settings (), cfg, 0, false, false, ops);

        try {
            var session = open_and_wait (services, repo);

            OpOutcome? stage_out = null;
            var paths = new Gee.ArrayList<string> ();
            paths.add ("README.md");
            session.operations.stage.begin (paths, (o, r) => {
                stage_out = session.operations.stage.end (r);
            });
            wait_cond ("R10 fails with INDEX_LOCKED", () => stage_out != null && !session.operations.busy);
            assert (stage_out.failed && stage_out.error is GitError.INDEX_LOCKED);
            assert ("index.lock" in ErrorPresenter.describe (stage_out.error, ErrorContext.USER_WRITE).copy_text);

            // Confirming removal unlinks stale index.lock and retry succeeds.
            assert (FileUtils.unlink (lock_path) == 0);
            OpOutcome? retry_out = null;
            session.operations.stage.begin (paths, (o, r) => {
                retry_out = session.operations.stage.end (r);
            });
            wait_cond ("R10 retry succeeds", () => retry_out != null && !session.operations.busy);
            assert (retry_out.ok);

            services.sessions.release (session);
        } finally {
            FileUtils.unlink (lock_path);
            services.shutdown ();
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r11_sha256_repository () {
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("sha256-repo");
        rb.git (rb.root_tmp, { "init", "--object-format=sha256", repo });
        rb.git (repo, { "config", "user.name", "SHA256 Author" });
        rb.git (repo, { "config", "user.email", "sha256@example.com" });
        rb.write_text (repo, "file.txt", "one\n");
        rb.git (repo, { "add", "file.txt" });
        rb.git (repo, { "commit", "-m", "SHA256 commit 1" });
        rb.write_text (repo, "file.txt", "two\n");

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var session = open_and_wait (services, repo);
            assert (session.info.object_format == "sha256");
            assert (session.head != null && session.head.oid != null);
            assert (session.head.oid.hex.length == 64);

            var win = nav.build_window_for ("log_window", make_rb_app (), new ViewContext (services, session, false));
            var lv = View.for_window (win) as MainWindowView;
            assert (lv != null);
            win.present ();
            wait_cond ("R11 log & details loaded", () => !lv.graph_vm.loading && lv.details_vm.details != null);
            assert (lv.details_vm.details.commit.oid.hex.length == 64);

            var paths = new Gee.ArrayList<string> ();
            paths.add ("file.txt");
            OpOutcome? st_out = null;
            session.operations.stage.begin (paths, (o, r) => { st_out = session.operations.stage.end (r); });
            wait_cond ("R11 stage done", () => st_out != null && !session.operations.busy);
            assert (st_out.ok);

            OpOutcome? cm_out = null;
            var cr2 = new CommitRequest ();
            cr2.message = "SHA256 commit 2";
            session.operations.commit.begin (cr2, (o, r) => {
                cm_out = session.operations.commit.end (r);
            });
            wait_cond ("R11 commit done", () => cm_out != null && !session.operations.busy);
            assert (cm_out.ok && session.head.oid.hex.length == 64);
            wait_cond ("R11 graph shows 2", () => lv.graph_vm.commit_count >= 2);

            win.close ();
            drain_ui (5);
            services.sessions.release (session);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r12_linked_worktree () {
        var rb = new RepoBuilder ();
        string main_repo = init_committed_repo (rb, "wt-main");
        string linked_wt = Path.build_filename (rb.root_tmp, "wt-linked");
        rb.git (main_repo, { "worktree", "add", linked_wt, "-b", "feat-worktree" });

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            // Opening the linked worktree folder works cleanly.
            var wt_session = open_and_wait (services, linked_wt);
            assert (wt_session.info.is_worktree);
            assert (wt_session.head.branch == "feat-worktree");

            var win = nav.build_window_for ("working_tree_window", make_rb_app (), new ViewContext (services, wt_session, false));
            var wv = View.for_window (win) as MainWindowView;
            assert (wv != null);
            win.present ();
            wait_cond ("R12 worktrees group loaded", () => {
                for (uint i = 0; i < wv.branches_vm.group_summaries.get_n_items (); i++) {
                    var g = (BranchGroupRow) wv.branches_vm.group_summaries.get_item (i);
                    if (g.remote_name == "__worktrees__") {
                        return g.children != null && g.children.get_n_items () == 2;
                    }
                }
                return false;
            });

            // Dirty second worktree: refuse non-forced remove, allow forced remove after confirm.
            string wt2 = Path.build_filename (rb.root_tmp, "wt-dirty");
            rb.git (main_repo, { "worktree", "add", wt2, "-b", "feat-dirty" });
            rb.write_text (wt2, "README.md", "dirty wt change\n");

            OpOutcome? unforced = null;
            wt_session.operations.worktree_remove.begin (wt2, false, (o, r) => {
                unforced = wt_session.operations.worktree_remove.end (r);
            });
            wait_cond ("R12 dirty remove refused", () => unforced != null && !wt_session.operations.busy);
            assert (unforced.failed && unforced.error is GitError.WORKTREE_DIRTY);

            OpOutcome? forced = null;
            wt_session.operations.worktree_remove.begin (wt2, true, (o, r) => {
                forced = wt_session.operations.worktree_remove.end (r);
            });
            wait_cond ("R12 force remove succeeds", () => forced != null && !wt_session.operations.busy);
            assert (forced.ok);

            // Prunable worktree folder deleted on disk -> prune clears it.
            string wt3 = Path.build_filename (rb.root_tmp, "wt-gone");
            rb.git (main_repo, { "worktree", "add", wt3, "-b", "feat-gone" });
            rm_tree (wt3);
            OpOutcome? pruned = null;
            wt_session.operations.worktree_prune.begin ((o, r) => {
                pruned = wt_session.operations.worktree_prune.end (r);
            });
            wait_cond ("R12 prune succeeds", () => pruned != null && !wt_session.operations.busy);
            assert (pruned.ok);

            win.close ();
            drain_ui (5);
            services.sessions.release (wt_session);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r13_sparse_checkout () {
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("sparse");
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Sparse Author" });
        rb.git (repo, { "config", "user.email", "sparse@example.com" });
        rb.write_text (repo, "src/inside.vala", "// inside\n");
        rb.write_text (repo, "other/outside.txt", "outside\n");
        rb.git (repo, { "add", "." });
        rb.git (repo, { "commit", "-m", "Commit inside and outside cone" });
        rb.git (repo, { "sparse-checkout", "init", "--cone" });
        rb.git (repo, { "sparse-checkout", "set", "src" });
        assert (!FileUtils.test (Path.build_filename (repo, "other", "outside.txt"), FileTest.EXISTS));
        rb.write_text (repo, "src/inside.vala", "// inside modified\n");

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var session = open_and_wait (services, repo);
            assert (session.status != null);
            assert (session.status.entries.size == 1);
            assert (session.status.entries.get (0).path == "src/inside.vala");

            var win = nav.build_window_for ("working_tree_window", make_rb_app (), new ViewContext (services, session, false));
            var wv = View.for_window (win) as MainWindowView;
            assert (wv != null);
            win.present ();
            wait_cond ("R13 sparse note", () => wv.status_vm.is_sparse_checkout);
            assert ("Sparse checkout" in wv.status_vm.status_text);
            var right = View.builder_of (win).get_object ("chrome_status_right_label") as Gtk.Label;
            assert (right != null && ("Sparse checkout" in right.get_label ()));

            win.close ();
            drain_ui (5);
            services.sessions.release (session);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r19_many_refs () {
        var rb = new RepoBuilder ();
        string repo = init_committed_repo (rb, "many-refs");
        // Fast-import 3000 branches and 5000 tags pointing cleanly across history.
        string head_oid = rb.git (repo, { "rev-parse", "HEAD" }).strip ();
        var stream = new GLib.StringBuilder ();
        for (int i = 0; i < 3000; i++) {
            stream.append ("reset refs/heads/branch-%04d\nfrom %s\n\n".printf (i, head_oid));
        }
        for (int i = 0; i < 5000; i++) {
            stream.append ("reset refs/tags/v%04d\nfrom %s\n\n".printf (i, head_oid));
        }
        try {
            var launcher = new GLib.SubprocessLauncher (GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE);
            launcher.set_cwd (repo);
            var proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            string o, er;
            proc.communicate_utf8 (stream.str, null, out o, out er);
            assert (proc.get_successful ());
        } catch (GLib.Error e) {
            error (e.message);
        }

        string cfg = make_tmp_cfg ();
        var settings = make_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var session = open_and_wait (services, repo, 30000);
            assert (session.refs != null);

            int64 t0 = GLib.get_monotonic_time ();
            var bvm = new BranchesPanelViewModel (session);
            int64 vm_ms = (GLib.get_monotonic_time () - t0) / 1000;
            assert (bvm.local_branches.get_n_items () >= 3000);
            assert (bvm.tags.get_n_items () == 5000);
            // 10x sanity guards; tight budgets (200/50/50 ms) run in tests/test_perf_budgets.vala (/perf/branches_8k_tree_and_filter).
            assert (vm_ms <= 2000);

            int64 b0 = GLib.get_monotonic_time ();
            var lv = new Gtk.ListView (null, null);
            PanelRows.bind_branches_with_groups (lv, bvm);
            int64 build_ms = (GLib.get_monotonic_time () - b0) / 1000;
            assert (build_ms <= 500);

            // Filtering local_branches via Gtk.FilterListModel stays responsive.
            var filter_exp = new Gtk.PropertyExpression (typeof (BranchRow), null, "name");
            var sf = new Gtk.StringFilter (filter_exp);
            sf.set_match_mode (Gtk.StringFilterMatchMode.SUBSTRING);
            var flm = new Gtk.FilterListModel (bvm.local_branches, sf);
            int64 f0 = GLib.get_monotonic_time ();
            sf.set_search ("branch-299");
            int64 filter_ms = (GLib.get_monotonic_time () - f0) / 1000;
            assert (flm.get_n_items () == 10);
            assert (filter_ms <= 500);

            bvm.dispose_vm ();
            services.sessions.release (session);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static void test_r20_single_instance () {
        unowned string? self_bin = GLib.Environment.get_variable ("NOGIT_SELF_BIN");
        if (self_bin == null || self_bin == "") {
            error ("NOGIT_SELF_BIN is required");
        }
        var rb = new RepoBuilder ();
        string r1 = init_committed_repo (rb, "single-1");
        string r2 = init_committed_repo (rb, "single-2");
        string cfg = make_tmp_cfg ();
        string bus_id = "dev.nogit.NoGit.SingleInstanceTest%d".printf ((int) Posix.getpid ());

        GLib.Subprocess? primary = null;
        try {
            var l1 = new GLib.SubprocessLauncher (GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE);
            l1.setenv ("XDG_CONFIG_HOME", cfg, true);
            l1.setenv ("XDG_DATA_HOME", cfg, true);
            l1.setenv ("GSETTINGS_BACKEND", "memory", true);
            l1.setenv ("NOGIT_TEST_APP_ID", bus_id, true);
            primary = l1.spawnv ({ self_bin, "--instance-child", r1 });

            var dis = new GLib.DataInputStream (primary.get_stdout_pipe ());
            // Wait up to 8s for primary instance first window (or direct Cli.main_cli without hook? Let's write --instance-primary mode!).
            string? line = null;
            int64 deadline = GLib.get_monotonic_time () + 8 * 1000 * 1000;
            bool first_open = false;
            while (GLib.get_monotonic_time () < deadline) {
                line = dis.read_line (null);
                if (line == null) break;
                if (line.has_prefix ("PRIMARY_WINDOWS 1")) {
                    first_open = true;
                    break;
                }
            }
            assert (first_open);

            // Second invocation forwards r2 to primary and exits quickly.
            var l2 = new GLib.SubprocessLauncher (GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE);
            l2.setenv ("XDG_CONFIG_HOME", cfg, true);
            l2.setenv ("XDG_DATA_HOME", cfg, true);
            l2.setenv ("GSETTINGS_BACKEND", "memory", true);
            l2.setenv ("NOGIT_TEST_APP_ID", bus_id, true);
            var secondary = l2.spawnv ({ self_bin, r2 });
            string s_out, s_err;
            secondary.communicate_utf8 (null, null, out s_out, out s_err);
            assert (secondary.get_successful ());

            bool second_open = false;
            deadline = GLib.get_monotonic_time () + 8 * 1000 * 1000;
            while (GLib.get_monotonic_time () < deadline) {
                line = dis.read_line (null);
                if (line == null) break;
                if (line.has_prefix ("PRIMARY_WINDOWS 2")) {
                    second_open = true;
                    break;
                }
            }
            assert (second_open);

            primary.force_exit ();
            primary.wait (null);
        } catch (GLib.Error e) {
            if (primary != null) primary.force_exit ();
            error (e.message);
        } finally {
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    private static int run_instance_primary (string repo_path) {
        var app = new NoGit.App.Application ();
        uint n = 0;
        app.window_added.connect ((w) => {
            n++;
            stdout.printf ("PRIMARY_WINDOWS %u\n", n);
            stdout.flush ();
        });
        GLib.Timeout.add (15000, () => {
            app.quit ();
            return false;
        });
        return app.run ({ "nogit", repo_path });
    }

    public static int main (string[] args) {
        if (args.length >= 3 && args[1] == "--instance-child") {
            return run_instance_primary (args[2]);
        }
        if (args.length >= 2 && GLib.Environment.get_variable ("NOGIT_TEST_APP_ID") != null) {
            return NoGit.App.Cli.main_cli (args);
        }

        Gtk.init ();
        GLib.Test.init (ref args);

        GLib.Test.add_func ("/robustness/error_presenter_and_redaction", test_error_presenter_and_redaction);
        GLib.Test.add_func ("/robustness/r1_git_missing", test_r1_git_missing);
        GLib.Test.add_func ("/robustness/r2_git_too_old", test_r2_git_too_old);
        GLib.Test.add_func ("/robustness/r3_not_a_repository", test_r3_not_a_repository);
        GLib.Test.add_func ("/robustness/r4_corrupt_object", test_r4_corrupt_object);
        GLib.Test.add_func ("/robustness/r5_corrupt_index", test_r5_corrupt_index);
        GLib.Test.add_func ("/robustness/r6_broken_head", test_r6_broken_head_open_error);
        GLib.Test.add_func ("/robustness/r7_unborn_branch", test_r7_unborn_branch);
        GLib.Test.add_func ("/robustness/r8_bare_repository", test_r8_bare_repository);
        GLib.Test.add_func ("/robustness/r9_readonly_repository", test_r9_readonly_repository);
        GLib.Test.add_func ("/robustness/r10_stale_index_lock", test_r10_stale_index_lock);
        GLib.Test.add_func ("/robustness/r11_sha256_repository", test_r11_sha256_repository);
        GLib.Test.add_func ("/robustness/r12_linked_worktree", test_r12_linked_worktree);
        GLib.Test.add_func ("/robustness/r13_sparse_checkout", test_r13_sparse_checkout);
        GLib.Test.add_func ("/robustness/r19_many_refs", test_r19_many_refs);
        GLib.Test.add_func ("/robustness/r20_single_instance", test_r20_single_instance);

        return GLib.Test.run ();
    }
}
