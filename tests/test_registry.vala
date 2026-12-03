using NoGit.Core;
using NoGit.Services;

namespace NoGitTests {

    private static string make_temp_dir (string prefix) {
        try {
            return GLib.DirUtils.make_tmp (prefix + "-XXXXXX");
        } catch (GLib.FileError e) {
            error ("make_tmp failed: %s", e.message);
        }
    }

    private static void remove_dir_recursive (string path) {
        var f = GLib.File.new_for_path (path);
        if (!f.query_exists (null)) return;
        try {
            if (f.query_file_type (GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null) == GLib.FileType.DIRECTORY) {
                var en = f.enumerate_children (GLib.FileAttribute.STANDARD_NAME,
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
                GLib.FileInfo? info;
                while ((info = en.next_file (null)) != null) {
                    remove_dir_recursive (GLib.Path.build_filename (path, info.get_name ()));
                }
            }
            f.delete (null);
        } catch (GLib.Error e) {
            // Ignore cleanup errors.
        }
    }

    private static void test_registry_persistence_dedup_and_corrupt_backup () {
        string cfg_dir = make_temp_dir ("nogit-reg-cfg");
        string repo_dir = make_temp_dir ("nogit-reg-repo");
        string link_parent = make_temp_dir ("nogit-reg-link");
        string link_path = GLib.Path.build_filename (link_parent, "repo-symlink");

        try {
            GLib.File.new_for_path (link_path).make_symbolic_link (repo_dir, null);
        } catch (GLib.Error e) {
            error ("symlink failed: %s", e.message);
        }

        var reg = new RepositoryRegistry (cfg_dir, 40);
        assert (reg.entries.get_n_items () == 0);

        var grp = reg.create_group ("Work");
        var e1 = reg.add (repo_dir, "MyRepo", grp.id);
        // Same repository via symlink must deduplicate to the same entry.
        var e2 = reg.add (link_path);
        assert (e1 == e2);
        assert (reg.entries.get_n_items () == 1);

        reg.touch_opened (e1, "main");
        assert (e1.last_opened != null);
        assert (e1.last_branch == "main");

        // Second repo for recent ordering.
        string repo2_dir = make_temp_dir ("nogit-reg-repo2");
        var e_other = reg.add (repo2_dir, "SecondRepo");
        var earlier = new GLib.DateTime.now_utc ().add_seconds (-60);
        e_other.last_opened = earlier;

        var rec = reg.recent (1);
        assert (rec.size == 1);
        assert (rec.get (0).id == e1.id);

        // Wait for debounced atomic save.
        assert (WatchHelpers.wait_until (() => {
            return GLib.FileUtils.test (reg.file_path, GLib.FileTest.IS_REGULAR);
        }, 1500));
        reg.flush_save ();

        // Inject unknown root and entry JSON fields and ensure round-trip preserves them.
        string json_text;
        try {
            GLib.FileUtils.get_contents (reg.file_path, out json_text);
            var parser = new Json.Parser ();
            parser.load_from_data (json_text, -1);
            var root_obj = parser.get_root ().get_object ();
            root_obj.set_string_member ("future_root_flag", "preserved");
            var arr = root_obj.get_array_member ("repositories");
            arr.get_object_element (0).set_string_member ("future_entry_meta", "ok");
            var gen = new Json.Generator ();
            gen.set_root (parser.get_root ());
            GLib.FileUtils.set_contents (reg.file_path, gen.to_data (null));
        } catch (GLib.Error e) {
            error (e.message);
        }

        // Reload registry and check missing state & unknown field preservation.
        var reg2 = new RepositoryRegistry (cfg_dir, 40);
        assert (reg2.entries.get_n_items () == 2);
        assert (reg2.groups.get_n_items () == 1);
        var loaded_first = reg2.find_by_path (repo_dir);
        assert (loaded_first != null);
        assert (loaded_first.last_branch == "main");

        // Remove repo2 directory from disk and verify check_missing_async marks it missing.
        remove_dir_recursive (repo2_dir);
        TestAsync.run ((done) => {
            reg2.check_missing_async.begin (null, (o, r) => {
                reg2.check_missing_async.end (r);
                done ();
            });
        });
        assert (!loaded_first.missing);
        assert (reg2.find_by_path (repo2_dir).missing);

        // Saving reg2 preserves future_root_flag and future_entry_meta.
        reg2.remove_group (grp.id);
        assert (loaded_first.group_id == null);
        reg2.flush_save ();
        try {
            GLib.FileUtils.get_contents (reg2.file_path, out json_text);
            assert (json_text.contains ("future_root_flag"));
            assert (json_text.contains ("future_entry_meta"));
        } catch (GLib.Error e) {
            error (e.message);
        }

        // Corrupt JSON triggers backup + empty load.
        try {
            GLib.FileUtils.set_contents (reg2.file_path, "{broken json!!");
        } catch (GLib.Error e) {
            error (e.message);
        }
        var reg_corrupt = new RepositoryRegistry (cfg_dir, 40);
        assert (reg_corrupt.entries.get_n_items () == 0);
        assert (reg_corrupt.last_backup_path != null);
        assert (GLib.FileUtils.test (reg_corrupt.last_backup_path, GLib.FileTest.IS_REGULAR));

        remove_dir_recursive (cfg_dir);
        remove_dir_recursive (repo_dir);
        remove_dir_recursive (link_parent);
    }

    private static void test_discovery_finds_repos_worktrees_submodules_skips_ignored () {
        var rb = new RepoBuilder ();
        string main_repo;
        string wt_repo;
        rb.build_linked_worktree (out main_repo, out wt_repo);
        string sub_parent = rb.build_submodule ();

        // Add ignored directories that must be skipped, plus a nested repo under node_modules.
        string ignored_nm = GLib.Path.build_filename (rb.root_tmp, "node_modules", "fake_pkg", ".git");
        GLib.DirUtils.create_with_parents (ignored_nm, 0755);
        string ignored_build = GLib.Path.build_filename (rb.root_tmp, "build-ci", "nested", ".git");
        GLib.DirUtils.create_with_parents (ignored_build, 0755);

        // Add a symlink cycle inside root_tmp.
        string loop_dir = GLib.Path.build_filename (rb.root_tmp, "loop_host");
        GLib.DirUtils.create_with_parents (loop_dir, 0755);
        string loop_link = GLib.Path.build_filename (loop_dir, "back");
        try {
            GLib.File.new_for_path (loop_link).make_symbolic_link (rb.root_tmp, null);
        } catch (GLib.Error e) {
            error (e.message);
        }

        var disc = new RepositoryDiscovery ();
        var roots = new Gee.ArrayList<GLib.File> ();
        roots.add (GLib.File.new_for_path (rb.root_tmp));

        bool finished_fired = false;
        disc.finished.connect (() => { finished_fired = true; });

        TestAsync.run ((done) => {
            disc.scan.begin (roots, null, (o, r) => {
                try {
                    disc.scan.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });

        assert (finished_fired);
        assert (!disc.scanning);
        assert (disc.directories_visited > 0);

        bool saw_main = false;
        bool saw_wt = false;
        bool saw_sub_parent = false;
        bool saw_sub = false;
        uint n = disc.results.get_n_items ();
        for (uint i = 0; i < n; i++) {
            var c = (DiscoveryCandidate) disc.results.get_item (i);
            assert (!c.path.contains ("node_modules"));
            assert (!c.path.contains ("build-ci"));
            if (c.path == PathUtil.canonical_path (main_repo)) {
                saw_main = true;
                assert (!c.is_worktree && !c.is_submodule);
            } else if (c.path == PathUtil.canonical_path (wt_repo)) {
                saw_wt = true;
                assert (c.is_worktree);
            } else if (c.path == PathUtil.canonical_path (sub_parent)) {
                saw_sub_parent = true;
            } else if (c.path.has_prefix (PathUtil.canonical_path (sub_parent) + "/") && c.is_submodule) {
                saw_sub = true;
            }
        }

        assert (saw_main && saw_wt && saw_sub_parent && saw_sub);
        rb.cleanup ();
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/services/registry/persistence_dedup_and_corrupt_backup", test_registry_persistence_dedup_and_corrupt_backup);
        Test.add_func ("/services/registry/discovery", test_discovery_finds_repos_worktrees_submodules_skips_ignored);
        return Test.run ();
    }
}
