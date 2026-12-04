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

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/services/integration/app_services_end_to_end", test_app_services_end_to_end);
        Test.add_func ("/services/integration/branches_panel_follows_external_branch", test_branches_panel_follows_external_branch);
        return Test.run ();
    }
}
