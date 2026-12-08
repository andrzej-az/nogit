using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;
using NoGit.UI;
using NoGit.App;

namespace NoGitTests {

    /**
     * Step 10.6 — Content and filesystem robustness tests (R14–R18):
     * submodules edge cases, huge file guard (40 MB / >200 MB / Blame / Compare),
     * binary sizes + image preview + Git LFS pointer card, non-UTF-8 commit messages,
     * and network filesystem polling.
     */
    private static string make_tmp_cfg_c () {
        try {
            return GLib.DirUtils.make_tmp ("nogit-robust-content-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
    }

    private static void rm_tree_c (string path) {
        if (GLib.FileUtils.test (path, GLib.FileTest.IS_DIR)
            && !GLib.FileUtils.test (path, GLib.FileTest.IS_SYMLINK)) {
            try {
                var d = GLib.Dir.open (path);
                string? name;
                while ((name = d.read_name ()) != null) {
                    rm_tree_c (Path.build_filename (path, name));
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

    private delegate bool ContentCondFn ();

    private static void wait_cond_c (string what, ContentCondFn fn, int timeout_ms = 15000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        while (!fn () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (false);
            if (!fn ()) {
                Thread.usleep (1000);
            }
        }
        if (!fn ()) {
            error ("Content robustness test timed out waiting for: %s", what);
        }
    }

    private static void drain_ui_c (int passes = 10) {
        var ctx = GLib.MainContext.default ();
        for (int i = 0; i < passes; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (1000);
        }
    }

    private static Gtk.Application? _rc_app = null;

    private static Gtk.Application make_rc_app () {
        if (_rc_app == null) {
            _rc_app = new Gtk.Application ("dev.nogit.NoGit.RobustContentTest", GLib.ApplicationFlags.NON_UNIQUE);
            try {
                _rc_app.register (null);
            } catch (GLib.Error e) {
                error (e.message);
            }
        }
        return _rc_app;
    }

    private static SettingsService make_content_settings () {
        return new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
    }

    private static string init_repo_c (RepoBuilder rb, string name) {
        string repo = rb.new_dir (name);
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Robust Author" });
        rb.git (repo, { "config", "user.email", "robust@example.com" });
        rb.write_text (repo, "README.md", "hello\n");
        rb.git (repo, { "add", "README.md" });
        rb.git (repo, { "commit", "-m", "Initial commit" });
        return repo;
    }

    private static RepositorySession open_and_wait_c (AppServices services, string path) {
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
        wait_cond_c ("open_and_wait: " + path, () => ready);
        return session;
    }

    private static void test_r14_submodule_missing_and_restore () {
        var rb = new RepoBuilder ();
        string sub_src = init_repo_c (rb, "sub-src");
        string parent = init_repo_c (rb, "parent-missing");
        rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", sub_src, "libs/sub" });
        rb.git (parent, { "commit", "-m", "Add submodule libs/sub" });

        // Delete the submodule working folder cleanly.
        rm_tree_c (Path.build_filename (parent, "libs", "sub"));
        assert (!FileUtils.test (Path.build_filename (parent, "libs", "sub"), FileTest.EXISTS));

        string cfg = make_tmp_cfg_c ();
        var services = new AppServices (new CliBackend (), make_content_settings (), cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var session = open_and_wait_c (services, parent);
            assert (session.submodules != null && session.submodules.size == 1);
            var sm = session.submodules.get (0);
            assert (sm.path == "libs/sub");
            assert (sm.state == SubmoduleState.MISSING);

            var win = nav.build_window_for ("working_tree_window", make_rc_app (), new ViewContext (services, session, false, false));
            var wv = View.for_window (win) as WorkingTreeView;
            assert (wv != null);
            win.present ();

            bool found_missing_row = false;
            for (uint i = 0; i < wv.repositories_vm.repositories.get_n_items (); i++) {
                var row = (RepoListRow) wv.repositories_vm.repositories.get_item (i);
                if (row.is_submodule && row.submodule_path == "libs/sub") {
                    assert (row.status_badge == "MISSING");
                    assert (row.can_restore);
                    found_missing_row = true;
                }
            }
            assert (found_missing_row);

            // Restore (`git submodule update -- libs/sub`) recreates folder without needing remote URL if cached in .git/modules/.
            OpOutcome? upd_out = null;
            session.operations.submodule_update.begin ("libs/sub", true, false, (o, r) => {
                upd_out = session.operations.submodule_update.end (r);
            });
            wait_cond_c ("R14 restore done", () => upd_out != null && !session.operations.busy);
            assert (upd_out.ok);
            assert (FileUtils.test (Path.build_filename (parent, "libs", "sub", "README.md"), FileTest.EXISTS));
            assert (session.submodules != null && session.submodules.get (0).state == SubmoduleState.SYNCED);

            win.close ();
            drain_ui_c (5);
            services.sessions.release (session);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree_c (cfg);
        }
    }

    private static void test_r14_submodule_bad_url_and_edit () {
        var rb = new RepoBuilder ();
        string good_sub = init_repo_c (rb, "good-sub");
        string parent = init_repo_c (rb, "parent-bad-url");
        rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", good_sub, "libs/bad" });
        rb.git (parent, { "commit", "-m", "Add libs/bad" });

        // Clone fresh parent so libs/bad is uninitialized, then break .gitmodules URL.
        string clone_dir = rb.new_dir ("parent-clone");
        rb.git (rb.root_tmp, { "-c", "protocol.file.allow=always", "clone", parent, clone_dir });
        rb.git (clone_dir, { "config", "user.name", "Robust Author" });
        rb.git (clone_dir, { "config", "user.email", "robust@example.com" });
        rb.git (clone_dir, { "config", "--file", ".gitmodules", "submodule.libs/bad.url", "https://nonexistent.invalid/team/sub.git" });

        string cfg = make_tmp_cfg_c ();
        var services = new AppServices (new CliBackend (), make_content_settings (), cfg, 0, false, false);

        try {
            var session = open_and_wait_c (services, clone_dir);
            OpOutcome? upd_out = null;
            session.operations.submodule_update.begin ("libs/bad", true, false, (o, r) => {
                upd_out = session.operations.submodule_update.end (r);
            });
            wait_cond_c ("R14 bad URL fails", () => upd_out != null && !session.operations.busy);
            assert (upd_out.failed);

            var pres = ErrorPresenter.describe (upd_out.error, ErrorContext.USER_WRITE, null, "Submodule Update");
            assert ("https://nonexistent.invalid/team/sub.git" in pres.message);
            assert (pres.action_kind == PresentedActionKind.SUBMODULE_URL_HELP);
            assert ("Sync" in pres.action_label);

            // RepoSettingsViewModel lets the user edit the URL & sync cleanly.
            var svm = new RepoSettingsViewModel (session);
            bool set_ok = false;
            bool set_done = false;
            svm.submodule_set_url_async.begin ("libs/bad", "https://example.org/fixed-sub.git", (o, r) => {
                set_ok = svm.submodule_set_url_async.end (r);
                set_done = true;
            });
            wait_cond_c ("R14 set_url done", () => set_done);
            assert (set_ok);
            string new_url = rb.git (clone_dir, { "config", "--file", ".gitmodules", "--get", "submodule.libs/bad.url" }).strip ();
            assert (new_url == "https://example.org/fixed-sub.git");
            svm.dispose_vm ();

            services.sessions.release (session);
        } finally {
            services.shutdown ();
            rb.cleanup ();
            rm_tree_c (cfg);
        }
    }

    private static void test_r14_submodule_sparse_and_embedded () {
        var rb = new RepoBuilder ();
        string sub_src = init_repo_c (rb, "sub-sparse");
        string parent = init_repo_c (rb, "parent-sparse-emb");
        rb.write_text (parent, "src/main.vala", "// main\n");
        rb.git (parent, { "add", "src/main.vala" });
        rb.git (parent, { "commit", "-m", "Add src" });
        rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", sub_src, "libs/emb" });
        rb.git (parent, { "commit", "-m", "Add libs/emb" });

        // First test embedded .git directory detection & manual-only absorbgitdirs offer.
        string emb_dir = Path.build_filename (parent, "libs", "emb");
        string emb_dot_git = Path.build_filename (emb_dir, ".git");
        assert (FileUtils.test (emb_dot_git, FileTest.IS_REGULAR));
        assert (FileUtils.unlink (emb_dot_git) == 0);
        // Relocate .git/modules/libs/emb -> libs/emb/.git cleanly with git tool
        string mod_dir = Path.build_filename (parent, ".git", "modules", "libs", "emb");
        assert (FileUtils.rename (mod_dir, emb_dot_git) == 0);
        rb.git (emb_dir, { "config", "--unset", "core.worktree" }, null, null, true);

        string cfg = make_tmp_cfg_c ();
        var services = new AppServices (new CliBackend (), make_content_settings (), cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;

        try {
            var session = open_and_wait_c (services, parent);
            assert (session.submodules != null && session.submodules.size == 1);
            assert (session.submodules.get (0).has_embedded_git_dir);

            var win = nav.build_window_for ("working_tree_window", make_rc_app (), new ViewContext (services, session, false, false));
            var wv = View.for_window (win) as WorkingTreeView;
            assert (wv != null);
            win.present ();
            wait_cond_c ("R14 absorb banner", () => wv.banner_vm.visible && wv.banner_vm.show_absorb_gitdirs);
            // Must NOT run absorbgitdirs automatically.
            assert (FileUtils.test (emb_dot_git, FileTest.IS_DIR));

            OpOutcome? abs_out = null;
            session.operations.submodule_absorbgitdirs.begin (null, (o, r) => {
                abs_out = session.operations.submodule_absorbgitdirs.end (r);
            });
            wait_cond_c ("R14 absorb done", () => abs_out != null && !session.operations.busy);
            assert (abs_out.ok);
            assert (!FileUtils.test (emb_dot_git, FileTest.IS_DIR));
            assert (!wv.banner_vm.show_absorb_gitdirs);

            win.close ();
            drain_ui_c (5);

            // Now deinit & enable sparse-checkout excluding libs/emb -> excluded without error or MISSING state.
            rb.git (parent, { "submodule", "deinit", "-f", "libs/emb" });
            rb.git (parent, { "sparse-checkout", "init", "--cone" });
            rb.git (parent, { "sparse-checkout", "set", "src" });
            bool refreshed = false;
            session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r);
                refreshed = true;
            });
            wait_cond_c ("R14 sparse refreshed", () => refreshed);
            assert (session.last_error == null);
            assert (session.submodules != null && session.submodules.size == 1);
            assert (session.submodules.get (0).state == SubmoduleState.SPARSE_EXCLUDED);

            var rvm = new RepositoriesPanelViewModel (services, session);
            for (uint i = 0; i < rvm.repositories.get_n_items (); i++) {
                var row = (RepoListRow) rvm.repositories.get_item (i);
                assert (!row.is_submodule);
            }
            rvm.dispose_vm ();
            services.sessions.release (session);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_tree_c (cfg);
        }
    }

    private static void test_r14_submodule_spaces_and_recorded_oid () {
        var rb = new RepoBuilder ();
        string child = init_repo_c (rb, "sub with spaces");
        rb.commit_file (child, "lib.txt", "v1\n", "Child v1");
        string recorded_hex = rb.git (child, { "rev-parse", "HEAD" }).strip ();

        string parent = init_repo_c (rb, "parent-sp");
        rb.commit_file (parent, "README.md", "hi\n", "Parent init");
        rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", child, "vendor/my lib" });
        rb.git (parent, { "commit", "-m", "Add submodule with space" });

        // Advance submodule HEAD without updating parent's recorded gitlink ('+' OUT_OF_DATE).
        string sm_dir = Path.build_filename (parent, "vendor", "my lib");
        rb.write_text (sm_dir, "lib.txt", "v2\n");
        rb.git (sm_dir, { "add", "lib.txt" });
        rb.git (sm_dir, { "commit", "-m", "Child v2" });
        string head_hex = rb.git (sm_dir, { "rev-parse", "HEAD" }).strip ();
        assert (head_hex != recorded_hex);

        string cfg = make_tmp_cfg_c ();
        var services = new AppServices (new CliBackend (), make_content_settings (), cfg, 0, false, false);
        try {
            var session = open_and_wait_c (services, parent);
            Gee.List<SubmoduleInfo>? subs = null;
            session.backend.submodules.begin (session.info, null, (o, r) => {
                try { subs = session.backend.submodules.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_cond_c ("submodule list parsed", () => subs != null);
            assert (subs.size == 1);
            var sm = subs.get (0);
            assert (sm.path == "vendor/my lib");
            assert (sm.state == SubmoduleState.OUT_OF_DATE);
            assert (sm.recorded_oid != null && sm.recorded_oid.hex == recorded_hex);
            assert (sm.head_oid != null && sm.head_oid.hex == head_hex);
            services.sessions.release (session);
        } finally {
            services.shutdown ();
            rb.cleanup ();
            rm_tree_c (cfg);
        }
    }

    private static void test_r15_large_file_guard () {
        // Pure threshold checks (40 MB vs 210 MB text vs 210 MB binary).
        var d40 = LargeFileGuard.evaluate_diff (40UL * 1024 * 1024, 2UL * 1024 * 1024, false, false, true);
        assert (d40.blocked && !d40.over_hard_limit && d40.can_show_anyway && "40 MB" in d40.notice_text);

        var d210_txt = LargeFileGuard.evaluate_diff (210UL * 1024 * 1024, 2UL * 1024 * 1024, false, false, true);
        assert (d210_txt.blocked && d210_txt.over_hard_limit && !d210_txt.can_show_anyway && d210_txt.can_open_in_compare);

        var d210_bin = LargeFileGuard.evaluate_diff (210UL * 1024 * 1024, 2UL * 1024 * 1024, true, false, true);
        assert (d210_bin.blocked && d210_bin.over_hard_limit && !d210_bin.can_show_anyway && !d210_bin.can_open_in_compare);

        // Integration: 2 MB real file diff + BlameViewModel with low cap.
        var rb = new RepoBuilder ();
        string repo = init_repo_c (rb, "large-file");
        var big_sb = new GLib.StringBuilder ();
        for (int i = 0; i < 40000; i++) {
            big_sb.append ("line-%06d abcdefghijklmnopqrstuvwxyz 0123456789\n".printf (i));
        }
        rb.write_text (repo, "huge.txt", "initial\n");
        rb.git (repo, { "add", "huge.txt" });
        rb.git (repo, { "commit", "-m", "Add small huge.txt" });
        rb.write_text (repo, "huge.txt", big_sb.str);

        string cfg = make_tmp_cfg_c ();
        var settings = make_content_settings ();
        settings.max_diff_bytes = 64 * 1024;
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);

        try {
            var session = open_and_wait_c (services, repo);
            WorkingFileRow? huge_row = null;
            foreach (var e in session.status.entries) {
                if (e.path == "huge.txt") {
                    huge_row = new WorkingFileRow (e, false);
                    break;
                }
            }
            assert (huge_row != null);

            var cvm = new ChangesPanelViewModel (session, settings);
            cvm.show_working_file (huge_row);
            wait_cond_c ("R15 diff notice", () => !cvm.busy && cvm.large_file_notice != null);
            assert (cvm.truncated);
            assert (cvm.large_file_can_show_anyway);
            assert (cvm.large_file_can_open_compare);
            assert ("MB" in cvm.large_file_notice || "KB" in cvm.large_file_notice);

            // "Show Anyway" loads full diff off-thread for this file.
            cvm.show_anyway ();
            wait_cond_c ("R15 show anyway loaded", () => !cvm.busy && !cvm.truncated && cvm.large_file_notice == null);
            assert (cvm.rows.size >= 40000);
            cvm.dispose_vm ();

            // BlameViewModel uses the same LargeFileGuard.
            var bvm = new BlameViewModel (session, new FileTarget ("huge.txt"));
            bvm.soft_limit_bytes = 64 * 1024;
            bvm.reload.begin ();
            wait_cond_c ("R15 blame guard", () => !bvm.loading && bvm.large_file_blocked);
            assert (bvm.large_file_can_show_anyway);
            assert (bvm.large_file_can_open_compare);

            bvm.show_anyway ();
            wait_cond_c ("R15 blame show anyway", () => !bvm.loading && !bvm.large_file_blocked);
            assert (bvm.lines.get_n_items () >= 40000);
            bvm.dispose_vm ();

            services.sessions.release (session);
        } finally {
            services.shutdown ();
            rb.cleanup ();
            rm_tree_c (cfg);
        }
    }

    // Minimal valid 1x1 transparent PNG bytes.
    private const uint8[] VALID_PNG_1X1 = {
        0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
        0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
        0x89, 0x00, 0x00, 0x00, 0x0a, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae,
        0x42, 0x60, 0x82
    };

    private static void test_r16_binary_image_and_lfs () {
        var rb = new RepoBuilder ();
        string repo = init_repo_c (rb, "bin-lfs");

        // 1) Binary PNG modification (with padded trailing comment bytes after IEND or different sizes).
        var png1 = new GLib.ByteArray ();
        png1.append (VALID_PNG_1X1);
        for (int i = 0; i < 4096; i++) png1.append ({ 0x00 });
        try {
            FileUtils.set_data (Path.build_filename (repo, "logo.png"), png1.data);
        } catch (GLib.FileError e) { error (e.message); }
        rb.git (repo, { "add", "logo.png" });
        rb.git (repo, { "commit", "-m", "Add logo v1" });

        var png2 = new GLib.ByteArray ();
        png2.append (VALID_PNG_1X1);
        for (int i = 0; i < 8192; i++) png2.append ({ 0x00 });
        try {
            FileUtils.set_data (Path.build_filename (repo, "logo.png"), png2.data);
        } catch (GLib.FileError e) { error (e.message); }
        rb.git (repo, { "add", "logo.png" });
        rb.git (repo, { "commit", "-m", "Update logo v2" });

        // 2) Git LFS pointer file.
        rb.write_text (repo, "asset.bin",
            "version https://git-lfs.github.com/spec/v1\n" +
            "oid sha256:4d7a214614ab2935c943f9e0ff69d22eadbb8f32b1258daaa5e2ca24d17e2393\n" +
            "size 2411725\n");
        rb.git (repo, { "add", "asset.bin" });
        rb.git (repo, { "commit", "-m", "Add LFS pointer" });

        string c_logo_oid = rb.git (repo, { "rev-parse", "HEAD~1" }).strip ();
        string c_lfs_oid = rb.git (repo, { "rev-parse", "HEAD" }).strip ();

        string cfg = make_tmp_cfg_c ();
        var settings = make_content_settings ();
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);

        try {
            var session = open_and_wait_c (services, repo);
            var cvm = new ChangesPanelViewModel (session, settings);

            // Verify binary PNG sizes + Gdk.Texture image preview.
            cvm.show_file (Oid.parse (c_logo_oid), new FileRow (new FileChange (
                ChangeKind.MODIFIED, "logo.png", "logo.png", 0, 0, 0, true, "100644", "100644"
            )));
            wait_cond_c ("R16 binary image", () => !cvm.busy && cvm.notice != null);
            assert ("Binary file," in cvm.notice);
            assert ("→" in cvm.notice);
            assert (cvm.image_preview_bytes != null);
            var tex = Gdk.Texture.from_bytes (cvm.image_preview_bytes);
            assert (tex.get_width () == 1 && tex.get_height () == 1);

            // Verify LFS pointer card replaces pointer diff lines.
            cvm.show_file (Oid.parse (c_lfs_oid), new FileRow (new FileChange (
                ChangeKind.ADDED, "asset.bin", null, 0, 3, 0, false, "000000", "100644"
            )));
            wait_cond_c ("R16 lfs card", () => !cvm.busy && cvm.lfs_pointer != null);
            assert ("Git LFS object" in cvm.notice);
            assert ("2.3 MB" in cvm.notice);
            assert ("4d7a" in cvm.notice);
            assert (cvm.rows.size == 0);

            cvm.dispose_vm ();
            services.sessions.release (session);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            rb.cleanup ();
            rm_tree_c (cfg);
        }
    }

    private static void test_r17_non_utf8_commit_messages () {
        var rb = new RepoBuilder ();
        string repo = init_repo_c (rb, "encoding");

        // 1) ISO-8859-1 encoded commit message (`i18n.commitEncoding=ISO-8859-1`).
        string latin1_msg_path = Path.build_filename (rb.root_tmp, "latin1-msg.txt");
        uint8[] latin1_bytes = { 'C', 'a', 'f', 0xE9, ' ', 't', 'e', 's', 't', '\n' }; // "Café test\n" in ISO-8859-1
        try {
            FileUtils.set_data (latin1_msg_path, latin1_bytes);
        } catch (GLib.FileError e) { error (e.message); }
        rb.write_text (repo, "iso.txt", "1\n");
        rb.git (repo, { "add", "iso.txt" });
        rb.git (repo, { "-c", "i18n.commitEncoding=ISO-8859-1", "commit", "--quiet", "-F", latin1_msg_path });
        string iso_oid = rb.git (repo, { "rev-parse", "HEAD" }).strip ();

        // 2) Invalid raw bytes claimed as UTF-8 -> must become U+FFFD cleanly without crash.
        string bad_msg_path = Path.build_filename (rb.root_tmp, "bad-utf8-msg.txt");
        uint8[] bad_bytes = { 'B', 'a', 'd', ' ', 0xFF, 0xFE, ' ', 'b', 'y', 't', 'e', 's', '\n' };
        try {
            FileUtils.set_data (bad_msg_path, bad_bytes);
        } catch (GLib.FileError e) { error (e.message); }
        rb.write_text (repo, "bad.txt", "2\n");
        rb.git (repo, { "add", "bad.txt" });
        rb.git (repo, { "-c", "i18n.commitEncoding=UTF-8", "commit", "--quiet", "-F", bad_msg_path });
        string bad_oid = rb.git (repo, { "rev-parse", "HEAD" }).strip ();

        string cfg = make_tmp_cfg_c ();
        var services = new AppServices (new CliBackend (), make_content_settings (), cfg, 0, false, false);

        try {
            var session = open_and_wait_c (services, repo);
            CommitDetails? det_iso = null;
            CommitDetails? det_bad = null;
            session.backend.commit_details.begin (session.info, Oid.parse (iso_oid), null, (o, r) => {
                try { det_iso = session.backend.commit_details.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_cond_c ("R17 iso details", () => det_iso != null);
            assert (det_iso.commit.subject == "Café test");
            assert (det_iso.message.validate ());

            session.backend.commit_details.begin (session.info, Oid.parse (bad_oid), null, (o, r) => {
                try { det_bad = session.backend.commit_details.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_cond_c ("R17 bad bytes details", () => det_bad != null);
            assert (det_bad.commit.subject.validate ());
            assert (det_bad.message.validate ());
            assert ("Bad " in det_bad.commit.subject);

            // Direct LogParser invalid UTF-8 byte sequence becomes U+FFFD cleanly without crashing.
            string sample_oid = "0123456789abcdef0123456789abcdef01234567";
            string[] fields = {
                sample_oid, "", "Auth", "a@e", "1700000000", "", "Comm", "c@e", "1700000000"
            };
            var ba = new GLib.ByteArray ();
            foreach (unowned string fld in fields) {
                ba.append (fld.data);
                ba.append ({ 0 });
            }
            ba.append ({ 'B', 'a', 'd', ' ', 0xFF, 0xFE, ' ', 'o', 'k', 0 });
            var parsed_bad = LogParser.parse_bytes (GLib.ByteArray.free_to_bytes ((owned) ba));
            assert (parsed_bad.size == 1);
            string parsed_subj = parsed_bad.get (0).subject;
            assert (parsed_subj.validate ());
            assert ("\uFFFD" in parsed_subj);

            // Graph log also decodes both cleanly.
            var gvm = new GraphPanelViewModel (session, services.settings);
            wait_cond_c ("R17 graph loaded", () => !gvm.loading && gvm.commit_count == 3);
            for (int i = 0; i < gvm.commit_count; i++) {
                var c = gvm.commit_at (i);
                assert (c != null && c.subject.validate ());
            }
            gvm.dispose_vm ();
            services.sessions.release (session);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            services.shutdown ();
            rb.cleanup ();
            rm_tree_c (cfg);
        }
    }

    private static void test_r18_network_folder_polling () {
        var rb = new RepoBuilder ();
        string repo = init_repo_c (rb, "nfs-repo");
        string cfg = make_tmp_cfg_c ();

        string? orig_fs = GLib.Environment.get_variable ("NOGIT_TEST_FS_TYPE");
        string? orig_poll = GLib.Environment.get_variable ("NOGIT_TEST_POLL_MS");
        GLib.Environment.set_variable ("NOGIT_TEST_FS_TYPE", "nfs", true);
        GLib.Environment.set_variable ("NOGIT_TEST_POLL_MS", "60", true);

        var services = new AppServices (new CliBackend (), make_content_settings (), cfg, 50, true, false);
        try {
            var session = open_and_wait_c (services, repo);
            assert (session.is_network_polling);
            var w = session.get_watcher ();
            assert (w != null && w.is_network_polling);
            assert (w.tree_monitor != null && w.tree_monitor.mode == WatchMode.POLLING);

            var svm = new RepositoryStatusViewModel (session);
            assert (svm.is_network_polling);
            assert ("Polling (network folder)" in svm.status_text);

            // Write an external file outside session.operations; polling detects & refreshes status cleanly.
            rb.write_text (repo, "external_nfs.txt", "changed on share\n");
            wait_cond_c ("R18 poll picks up external change", () => {
                if (session.status == null) return false;
                foreach (var e in session.status.entries) {
                    if (e.path == "external_nfs.txt") return true;
                }
                return false;
            }, 5000);

            svm.dispose_vm ();
            services.sessions.release (session);
        } finally {
            services.shutdown ();
            if (orig_fs != null) GLib.Environment.set_variable ("NOGIT_TEST_FS_TYPE", orig_fs, true);
            else GLib.Environment.unset_variable ("NOGIT_TEST_FS_TYPE");
            if (orig_poll != null) GLib.Environment.set_variable ("NOGIT_TEST_POLL_MS", orig_poll, true);
            else GLib.Environment.unset_variable ("NOGIT_TEST_POLL_MS");
            rb.cleanup ();
            rm_tree_c (cfg);
        }
    }

    public static int main (string[] args) {
        Gtk.init ();
        GLib.Test.init (ref args);

        GLib.Test.add_func ("/robustness/r14_submodule_missing_and_restore", test_r14_submodule_missing_and_restore);
        GLib.Test.add_func ("/robustness/r14_submodule_bad_url_and_edit", test_r14_submodule_bad_url_and_edit);
        GLib.Test.add_func ("/robustness/r14_submodule_sparse_and_embedded", test_r14_submodule_sparse_and_embedded);
        GLib.Test.add_func ("/robustness/r14_submodule_spaces_and_recorded_oid", test_r14_submodule_spaces_and_recorded_oid);
        GLib.Test.add_func ("/robustness/r15_large_file_guard", test_r15_large_file_guard);
        GLib.Test.add_func ("/robustness/r16_binary_image_and_lfs", test_r16_binary_image_and_lfs);
        GLib.Test.add_func ("/robustness/r17_non_utf8_commit_messages", test_r17_non_utf8_commit_messages);
        GLib.Test.add_func ("/robustness/r18_network_folder_polling", test_r18_network_folder_polling);

        return GLib.Test.run ();
    }
}
