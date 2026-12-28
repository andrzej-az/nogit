using NoGit.Core;
using NoGit.Services;

namespace NoGitTests {

    /*
     * Makes symlink `link_path` -> `target`. Windows allows that only in Developer Mode or an
     * elevated process: there a failure returns false and the caller skips what needs the link.
     * Elsewhere a failure ends the test.
     */
    private static bool try_symlink (string link_path, string target) {
        try {
            GLib.File.new_for_path (link_path).make_symbolic_link (target, null);
            return true;
        } catch (GLib.Error e) {
#if WINDOWS
            GLib.Test.message ("No symlink support (%s): skipping the symlink checks.", e.message);
            return false;
#else
            error ("symlink failed: %s", e.message);
#endif
        }
    }

    private static void test_registry_persistence_dedup_and_corrupt_backup () {
        string cfg_dir = TestHelpers.make_temp_dir ("nogit-reg-cfg");
        string repo_dir = TestHelpers.make_temp_dir ("nogit-reg-repo");
        string link_parent = TestHelpers.make_temp_dir ("nogit-reg-link");
        string link_path = GLib.Path.build_filename (link_parent, "repo-symlink");

        bool have_link = try_symlink (link_path, repo_dir);

        var reg = new RepositoryRegistry (cfg_dir, 40);
        assert (reg.entries.get_n_items () == 0);

        var grp = reg.create_group ("Work");
        var e1 = reg.add (repo_dir, "MyRepo", grp.id);
        // Same repository via symlink must deduplicate to the same entry.
        if (have_link) {
            var e2 = reg.add (link_path);
            assert (e1 == e2);
        }
        assert (reg.entries.get_n_items () == 1);

        reg.touch_opened (e1, "main");
        assert (e1.last_opened != null);
        assert (e1.last_branch == "main");

        // Second repo for recent ordering.
        string repo2_dir = TestHelpers.make_temp_dir ("nogit-reg-repo2");
        var e_other = reg.add (repo2_dir, "SecondRepo");
        assert (!e_other.explicit_submodule);
        assert (reg.add_submodule (repo2_dir) == e_other);
        assert (e_other.explicit_submodule);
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
        assert (!loaded_first.explicit_submodule);
        assert (reg2.find_by_path (repo2_dir).explicit_submodule);

        // Remove repo2 directory from disk and verify check_missing_async marks it missing.
        TestHelpers.remove_tree (repo2_dir);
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

        TestHelpers.remove_tree (cfg_dir);
        TestHelpers.remove_tree (repo_dir);
        TestHelpers.remove_tree (link_parent);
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
        try_symlink (loop_link, rb.root_tmp);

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

    /* A linked worktree as git lays it out: <main>/.git/worktrees/<id> with commondir, and a .git file. */
    private static string make_linked_worktree_layout (string root, string id) throws Error {
        string main_dir = Path.build_filename (root, "app");
        string admin = Path.build_filename (main_dir, ".git", "worktrees", id);
        DirUtils.create_with_parents (admin, 0755);
        FileUtils.set_contents (Path.build_filename (admin, "commondir"), "../..\n");
        string linked = Path.build_filename (root, "app-" + id);
        DirUtils.create_with_parents (linked, 0755);
        FileUtils.set_contents (Path.build_filename (linked, ".git"), "gitdir: %s\n".printf (admin));
        return linked;
    }

    private static void test_registry_folds_linked_worktrees () {
        try {
            string root = TestHelpers.make_temp_dir ("nogit-reg-wt");
            string main_dir = Path.build_filename (root, "app");
            string linked = make_linked_worktree_layout (root, "login");
            string linked2 = make_linked_worktree_layout (root, "hotfix");
            // A submodule's .git file points into modules/, which has no commondir.
            string sub_admin = Path.build_filename (main_dir, ".git", "modules", "lib");
            DirUtils.create_with_parents (sub_admin, 0755);
            string sub = Path.build_filename (main_dir, "lib");
            DirUtils.create_with_parents (sub, 0755);
            FileUtils.set_contents (Path.build_filename (sub, ".git"), "gitdir: ../.git/modules/lib\n");

            string canon_main = PathUtil.canonical_path (main_dir);
            assert (RepositoryRegistry.linked_worktree_main_root (linked) == canon_main);
            assert (RepositoryRegistry.linked_worktree_main_root (main_dir) == null);
            assert (RepositoryRegistry.linked_worktree_main_root (sub) == null);
            assert (RepositoryRegistry.linked_worktree_main_root (Path.build_filename (root, "nope")) == null);

            // An entry for a linked worktree becomes its repository's entry, keeping its group.
            var reg = new RepositoryRegistry (null, 40, true);
            var grp = reg.create_group ("Work");
            reg.add (linked, null, grp.id);
            var main_entry = reg.fold_linked_worktree (linked, main_dir);
            assert (reg.entries.get_n_items () == 1);
            assert (main_entry.path == canon_main && main_entry.name == "app" && main_entry.group_id == grp.id);
            // With the repository listed, another linked entry is just dropped.
            reg.add (linked2);
            assert (reg.fold_linked_worktree (linked2, main_dir) == main_entry);
            assert (reg.entries.get_n_items () == 1);
            // Folding with nothing listed adds the repository.
            var reg2 = new RepositoryRegistry (null, 40, true);
            assert (reg2.fold_linked_worktree (linked, main_dir).path == canon_main);
            assert (reg2.entries.get_n_items () == 1);

            // Saved entries from older builds fold on load.
            string cfg_dir = TestHelpers.make_temp_dir ("nogit-reg-wt-cfg");
            var saved = new RepositoryRegistry (cfg_dir, 40);
            saved.add (linked, "custom name");
            saved.add (linked2);
            saved.flush_save ();
            var loaded = new RepositoryRegistry (cfg_dir, 40);
            assert (loaded.entries.get_n_items () == 1);
            var e = (RepositoryEntry) loaded.entries.get_item (0);
            assert (e.path == canon_main && e.name == "custom name");
        } catch (Error e) {
            error ("%s", e.message);
        }
    }

    private static void test_registry_move_repository_and_group () {
        string cfg_dir = TestHelpers.make_temp_dir ("nogit-reg-move-cfg");
        string repo1_dir = TestHelpers.make_temp_dir ("nogit-reg-move-r1");
        string repo2_dir = TestHelpers.make_temp_dir ("nogit-reg-move-r2");
        string adhoc_dir = TestHelpers.make_temp_dir ("nogit-reg-move-adhoc");

        var reg = new RepositoryRegistry (cfg_dir, 40);
        var g_work = reg.create_group ("Work");
        var g_web = reg.create_group ("Web", null, g_work.id);
        var g_personal = reg.create_group ("Personal");
        var e1 = reg.add (repo1_dir, "RepoOne");
        var e2 = reg.add (repo2_dir, "RepoTwo", g_work.id);
        assert (e2.group_id == g_work.id);

        // is_self_or_descendant_group checks self and nested children.
        assert (reg.is_self_or_descendant_group (g_work.id, g_work.id));
        assert (reg.is_self_or_descendant_group (g_work.id, g_web.id));
        assert (!reg.is_self_or_descendant_group (g_web.id, g_work.id));
        assert (!reg.is_self_or_descendant_group (g_work.id, g_personal.id));

        // move_repository: top level -> group, group -> another group, group -> top level (null / "").
        assert (!reg.move_repository (repo1_dir, null));
        assert (!reg.move_repository (repo1_dir, ""));
        assert (!reg.move_repository (repo1_dir, "nonexistent-group"));
        assert (reg.move_repository (repo1_dir, g_work.id));
        assert (e1.group_id == g_work.id);
        assert (!reg.move_repository (repo1_dir, g_work.id));
        assert (reg.move_repository (repo1_dir, g_personal.id));
        assert (e1.group_id == g_personal.id);
        assert (reg.move_repository (repo1_dir, ""));
        assert (e1.group_id == null);

        // Unregistered repository: moving to top level is no-op; moving into group auto-registers it.
        assert (!reg.move_repository (adhoc_dir, null, "AdhocRepo"));
        assert (reg.find_by_path (adhoc_dir) == null);
        assert (reg.move_repository (adhoc_dir, g_web.id, "AdhocRepo"));
        var e_adhoc = reg.find_by_path (adhoc_dir);
        assert (e_adhoc != null && e_adhoc.name == "AdhocRepo" && e_adhoc.group_id == g_web.id);

        // move_group: nest, reject self & descendant cycles, move to top level.
        assert (!reg.move_group (g_work.id, g_work.id));
        assert (!reg.move_group (g_work.id, g_web.id));
        assert (!reg.move_group (g_work.id, "nonexistent-group"));
        assert (!reg.move_group (g_work.id, null));
        assert (reg.move_group (g_work.id, g_personal.id));
        assert (g_work.parent_id == g_personal.id);
        assert (reg.is_self_or_descendant_group (g_personal.id, g_web.id));
        assert (!reg.move_group (g_personal.id, g_web.id));
        assert (reg.move_group (g_web.id, ""));
        assert (g_web.parent_id == null);

        // Persistence round-trip.
        reg.flush_save ();
        var reg2 = new RepositoryRegistry (cfg_dir, 40);
        assert (reg2.find_by_path (repo1_dir).group_id == null);
        assert (reg2.find_by_path (repo2_dir).group_id == g_work.id);
        assert (reg2.find_by_path (adhoc_dir).group_id == g_web.id);
        assert (reg2.find_group (g_work.id).parent_id == g_personal.id);
        assert (reg2.find_group (g_web.id).parent_id == null);

        // Malformed cyclic JSON must terminate in is_self_or_descendant_group.
        string cyclic_json = """{"version":1,"groups":[{"id":"g1","name":"A","parent_id":"g2","expanded":true},{"id":"g2","name":"B","parent_id":"g1","expanded":true}],"repositories":[]}""";
        try {
            GLib.FileUtils.set_contents (reg2.file_path, cyclic_json);
        } catch (GLib.Error e) {
            error (e.message);
        }
        var reg_cyc = new RepositoryRegistry (cfg_dir, 40);
        assert (!reg_cyc.is_self_or_descendant_group ("other", "g1"));
        assert (reg_cyc.is_self_or_descendant_group ("g2", "g1"));

        TestHelpers.remove_tree (cfg_dir);
        TestHelpers.remove_tree (repo1_dir);
        TestHelpers.remove_tree (repo2_dir);
        TestHelpers.remove_tree (adhoc_dir);
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/services/registry/persistence_dedup_and_corrupt_backup", test_registry_persistence_dedup_and_corrupt_backup);
        Test.add_func ("/services/registry/discovery", test_discovery_finds_repos_worktrees_submodules_skips_ignored);
        Test.add_func ("/services/registry/move_repository_and_group", test_registry_move_repository_and_group);
        Test.add_func ("/services/registry/folds_linked_worktrees", test_registry_folds_linked_worktrees);
        return Test.run ();
    }
}
