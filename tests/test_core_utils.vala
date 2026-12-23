using NoGit.Core;

namespace NoGitTests {

    private static string make_tmp (string prefix) {
        try {
            return GLib.DirUtils.make_tmp (prefix + "-XXXXXX");
        } catch (GLib.FileError e) {
            error ("make_tmp failed: %s", e.message);
        }
    }

    private static void test_lru_cache () {
        // Count eviction + get() refreshes recency
        var cache = new LruCache<string, string> (2, 100);
        cache.set ("a", "alpha", 10);
        cache.set ("b", "beta", 10);
        assert (cache.count == 2);
        assert (cache.total_cost == 20);
        assert (cache.get ("a") == "alpha"); // refreshes "a", so "b" is LRU
        cache.set ("c", "gamma", 10);
        assert (cache.count == 2);
        assert (cache.get ("b") == null);
        assert (cache.get ("a") == "alpha");
        assert (cache.get ("c") == "gamma");

        // Cost eviction
        var cost_cache = new LruCache<string, string> (100, 25);
        cost_cache.set ("k1", "v1", 10);
        cost_cache.set ("k2", "v2", 10);
        assert (cost_cache.total_cost == 20);
        cost_cache.set ("k3", "v3", 15); // evicts k1 -> 25 total
        assert (cost_cache.get ("k1") == null);
        assert (cost_cache.get ("k2") == "v2");
        assert (cost_cache.get ("k3") == "v3");
        assert (cost_cache.total_cost == 25);

        // Oversized single entry not cached
        cost_cache.set ("huge", "vhuge", 30);
        assert (cost_cache.get ("huge") == null);

        // remove_where
        cost_cache.set ("repo1:a", "1", 5);
        cost_cache.set ("repo1:b", "2", 5);
        cost_cache.set ("repo2:a", "3", 5);
        cost_cache.remove_where ((k) => { return k.has_prefix ("repo1:"); });
        assert (cost_cache.get ("repo1:a") == null);
        assert (cost_cache.get ("repo1:b") == null);
        assert (cost_cache.get ("repo2:a") == "3");
    }

    private static void test_json_store () {
        string dir = make_tmp ("nogit-json-store");
        try {
            string path = Path.build_filename (dir, "nested", "data.json");
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("version");
            b.add_int_value (1);
            b.set_member_name ("extra_field");
            b.add_string_value ("preserved");
            b.end_object ();

            JsonStore.save_atomic (path, b.get_root ());
            string? backup;
            var loaded = JsonStore.load_or_backup (path, out backup);
            assert (loaded != null);
            assert (backup == null);
            assert (loaded.get_object ().get_string_member ("extra_field") == "preserved");

            // Corrupt JSON -> backed up + returns null
            FileUtils.set_contents (path, "{corrupt json");
            var corrupt_loaded = JsonStore.load_or_backup (path, out backup);
            assert (corrupt_loaded == null);
            assert (backup != null);
            assert (FileUtils.test (backup, FileTest.IS_REGULAR));
            assert (!FileUtils.test (path, FileTest.EXISTS));
        } catch (GLib.Error e) {
            error ("JsonStore test failed: %s", e.message);
        } finally {
            TestHelpers.remove_tree (dir);
        }
    }

    private static void test_debouncer () {
        // Restarting extends delay up to max_delay_ms
        var loop = new GLib.MainLoop ();
        var deb = new Debouncer (40, 120);
        int fires = 0;
        int64 t0 = GLib.get_monotonic_time ();
        int64 fired_at = 0;

        deb.triggered.connect (() => {
            fires++;
            fired_at = GLib.get_monotonic_time ();
            loop.quit ();
        });

        deb.trigger ();
        // Trigger repeatedly every 15 ms; max_delay_ms=120 must still fire it within ~150 ms.
        uint kicker = GLib.Timeout.add (15, () => {
            if (fires > 0) {
                return GLib.Source.REMOVE;
            }
            deb.trigger ();
            return GLib.Source.CONTINUE;
        });
        uint guard = GLib.Timeout.add (2000, () => {
            error ("Debouncer timed out");
        });
        loop.run ();
        GLib.Source.remove (kicker);
        GLib.Source.remove (guard);

        assert (fires == 1);
        int64 elapsed_ms = (fired_at - t0) / 1000;
        assert (elapsed_ms >= 35 && elapsed_ms < 500);

        // Cancel prevents firing
        deb.trigger ();
        assert (deb.is_pending);
        deb.cancel ();
        assert (!deb.is_pending);
    }

    private static void test_model_equality () {
        Oid o1 = Oid.parse (string.nfill (40, '1'));
        Oid o2 = Oid.parse (string.nfill (40, '2'));
        var dt1 = new GLib.DateTime.utc (2026, 12, 3, 12, 0, 0);
        var dt2 = new GLib.DateTime.utc (2026, 12, 3, 13, 0, 0);

        var h1 = new HeadInfo ("main", o1, false, false);
        var h2 = new HeadInfo ("main", o1, false, false);
        var h3 = new HeadInfo ("dev", o1, false, false);
        assert (h1.equal_to (h2));
        assert (!h1.equal_to (h3));
        assert (!h1.equal_to (null));

        var u1 = new UpstreamTrack ("origin/main", 1, 2, false);
        var u2 = new UpstreamTrack ("origin/main", 1, 2, false);
        var u3 = new UpstreamTrack ("origin/main", 1, 2, true);
        assert (u1.equal_to (u2) && !u1.equal_to (u3));

        var r1 = new Ref ("refs/heads/main", "main", RefKind.LOCAL_BRANCH, o1, o1, true, null, u1);
        var r2 = new Ref ("refs/heads/main", "main", RefKind.LOCAL_BRANCH, o1, o1, true, null, u2);
        var r3 = new Ref ("refs/heads/main", "main", RefKind.LOCAL_BRANCH, o2, o2, true, null, null);
        assert (r1.equal_to (r2) && !r1.equal_to (r3));

        var se1 = new StatusEntry ("a.txt", null, FileStatus.MODIFIED, FileStatus.UNMODIFIED,
            ConflictKind.NONE, false, -1, new GLib.Bytes ("a".data), null);
        var se2 = new StatusEntry ("a.txt", null, FileStatus.MODIFIED, FileStatus.UNMODIFIED,
            ConflictKind.NONE, false, -1, new GLib.Bytes ("a".data), null);
        var se3 = new StatusEntry ("a.txt", null, FileStatus.MODIFIED, FileStatus.MODIFIED,
            ConflictKind.NONE, false, -1, new GLib.Bytes ("b".data), null);
        assert (se1.equal_to (se2) && !se1.equal_to (se3));

        var l1 = new Gee.ArrayList<StatusEntry> ();
        l1.add (se1);
        var l2 = new Gee.ArrayList<StatusEntry> ();
        l2.add (se2);
        var s1 = new StatusSnapshot (new BranchStatus (o1, "main", "origin/main", 1, 0, 2), l1);
        var s2 = new StatusSnapshot (new BranchStatus (o1, "main", "origin/main", 1, 0, 2), l2);
        var s3 = new StatusSnapshot (new BranchStatus (o1, "main", "origin/main", 2, 0, 2), l2);
        assert (s1.equal_to (s2) && !s1.equal_to (s3));

        var st1 = new StashEntry (0, o1, "WIP", dt1);
        var st2 = new StashEntry (0, o1, "WIP", dt1);
        var st3 = new StashEntry (0, o1, "WIP", dt2);
        assert (st1.equal_to (st2) && !st1.equal_to (st3));

        var c1 = new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "user.name", "Alice");
        var c2 = new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "user.name", "Alice");
        var c3 = new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "user.name", null);
        assert (c1.equal_to (c2) && !c1.equal_to (c3));

        var cl1 = new Gee.ArrayList<ConfigEntry> ();
        cl1.add (c1);
        var cl2 = new Gee.ArrayList<ConfigEntry> ();
        cl2.add (c2);
        assert (new ConfigSnapshot (cl1).equal_to (new ConfigSnapshot (cl2)));
    }

    private static void test_similarity_and_distinctive () {
        assert (Similarity.normalize_line ("  int   foo  =  1; \r", true) == "int foo = 1;");
        assert (Similarity.normalize_line ("  int   foo  =  1; \r", false) == "  int   foo  =  1; ");

        string sel = "{\n  alpha_beta_gamma ();\n  // a comment\n  unique_investigate_symbol_xyz (x, y);\n}\n";
        var picks = Similarity.distinctive_substrings (sel, 2);
        assert (picks.size == 2);
        assert (picks.get (0).contains ("unique_investigate_symbol_xyz"));

        string[] needle = {
            "public int compute_value (int a, int b) {",
            "    int sum = a + b;",
            "    return sum * 2;",
            "}"
        };
        string[] hay = {
            "// preamble",
            "    public  int   compute_value (int a, int b) {",
            "        int   sum = a + b;",
            "        return sum * 2;",
            "    }",
            "// footer"
        };
        int bs = 0;
        int be = 0;
        double sim_ws = Similarity.best_window (needle, hay, true, out bs, out be);
        assert (sim_ws >= 0.99);
        assert (bs == 2 && be == 5);

        double sim_strict = Similarity.best_window (needle, hay, false, out bs, out be);
        assert (sim_strict < 1.0 && sim_strict > 0.6);

        // 20k-line performance budget (< 100 ms)
        var big = new string[20000];
        for (int i = 0; i < 20000; i++) {
            big[i] = "line number %d filler padding value".printf (i);
        }
        big[15430] = needle[0];
        big[15431] = needle[1];
        big[15432] = needle[2];
        big[15433] = needle[3];
        int64 t0 = GLib.get_monotonic_time ();
        double big_sim = Similarity.best_window (needle, big, false, out bs, out be);
        int64 elapsed_ms = (GLib.get_monotonic_time () - t0) / 1000;
        assert (big_sim >= 0.99);
        assert (bs == 15431 && be == 15434);
        // 10x sanity guard; tight 100 ms budget runs in tests/test_perf_budgets.vala (/perf/similarity_20k).
        assert (elapsed_ms < 1000);
    }

    private static void test_windows_path_normalize () {
        // Separators, drive-letter case, "." / ".." and repeated separators.
        assert (PathUtil.normalize_windows_path ("c:/Users/me/repo") == "C:\\Users\\me\\repo");
        assert (PathUtil.normalize_windows_path ("C:\\Users\\me\\repo\\") == "C:\\Users\\me\\repo");
        assert (PathUtil.normalize_windows_path ("C:\\a\\.\\b\\..\\c//d") == "C:\\a\\c\\d");
        assert (PathUtil.normalize_windows_path ("C:\\..\\..") == "C:\\");
        assert (PathUtil.normalize_windows_path ("c:/") == "C:\\");
        // UNC shares and extended-length prefixes.
        assert (PathUtil.normalize_windows_path ("//srv/share/x/") == "\\\\srv\\share\\x");
        assert (PathUtil.normalize_windows_path ("\\\\srv\\share") == "\\\\srv\\share");
        assert (PathUtil.normalize_windows_path ("\\\\?\\C:\\x") == "C:\\x");
        assert (PathUtil.normalize_windows_path ("\\\\?\\UNC\\srv\\share\\x") == "\\\\srv\\share\\x");
        // Relative and drive-relative paths only get separators converted.
        assert (PathUtil.normalize_windows_path ("a/b/../c") == "a\\b\\..\\c");
        assert (PathUtil.normalize_windows_path ("c:foo/bar") == "C:foo\\bar");

        assert (PathUtil.is_windows_absolute ("C:\\x"));
        assert (PathUtil.is_windows_absolute ("c:/x"));
        assert (PathUtil.is_windows_absolute ("\\\\srv\\share"));
        assert (!PathUtil.is_windows_absolute ("C:x"));
        assert (!PathUtil.is_windows_absolute ("/home/me"));
        assert (!PathUtil.is_windows_absolute ("relative\\x"));
    }

    private static void test_path_containment () {
        // Unix rules: byte comparison, "/" separator, a sibling with a shared prefix is outside.
        assert (PathUtil.is_inside_for ("/a/b", "/a/b/c", false, false));
        assert (!PathUtil.is_inside_for ("/a/b", "/a/b", false, false));
        assert (PathUtil.is_inside_for ("/a/b", "/a/b", true, false));
        assert (!PathUtil.is_inside_for ("/a/b", "/a/bc", true, false));
        assert (!PathUtil.is_inside_for ("/a/B", "/a/b/c", true, false));
        assert (PathUtil.is_inside_for ("/", "/x", false, false));
        assert (PathUtil.same_path_for ("/a/b", "/a/b", false));
        assert (!PathUtil.same_path_for ("/a/b", "/A/b", false));

        // Windows rules: any separator, any case, normalized first.
        assert (PathUtil.is_inside_for ("C:\\Repo\\.git\\modules", "c:/repo/.git/modules/sub", false, true));
        assert (!PathUtil.is_inside_for ("C:\\Repo\\.git\\modules", "C:/repo/.git/modules/", false, true));
        assert (PathUtil.is_inside_for ("C:\\Repo", "c:\\repo\\", true, true));
        assert (!PathUtil.is_inside_for ("C:\\Repo", "C:\\Repository", true, true));
        assert (PathUtil.is_inside_for ("C:\\", "C:\\x", false, true));
        assert (PathUtil.is_inside_for ("\\\\srv\\share", "//SRV/share/x", false, true));
        assert (PathUtil.same_path_for ("C:/Users/Me", "c:\\users\\me\\", true));
        assert (!PathUtil.same_path_for ("C:\\a", "D:\\a", true));
    }

    private static void test_windows_local_url () {
        assert (PathUtil.is_windows_style_local_path ("C:\\repos\\x"));
        assert (PathUtil.is_windows_style_local_path ("C:/repos/x"));
        assert (PathUtil.is_windows_style_local_path ("\\\\srv\\share\\x.git"));
        assert (PathUtil.is_windows_style_local_path (".\\x"));
        assert (PathUtil.is_windows_style_local_path ("..\\x"));
        assert (PathUtil.is_windows_style_local_path ("\\repos\\x"));  // rooted on the current drive
        assert (!PathUtil.is_windows_style_local_path ("git@github.com:o/r.git"));
        assert (!PathUtil.is_windows_style_local_path ("https://host/r.git"));
        assert (!PathUtil.is_windows_style_local_path ("host:path"));
    }

    private static void test_git_relative_path () {
        var root = GLib.File.new_for_path ("/tmp/nogit-rel-root");
        assert (PathUtil.git_relative_path (root, root.get_child ("a").get_child ("b.txt")) == "a/b.txt");
        assert (PathUtil.git_relative_path (root, GLib.File.new_for_path ("/tmp/elsewhere")) == null);
        assert (PathUtil.same_path ("/a/b", "/a/b"));
        assert (PathUtil.is_strictly_inside ("/a", "/a/b") && !PathUtil.is_strictly_inside ("/a", "/a"));
        assert (PathUtil.is_inside_or_same ("/a", "/a"));
    }

    private static void test_git_shell_quote_and_random () {
        // Same POSIX single-quoting everywhere; Windows also turns separators into '/'.
        assert (PathUtil.git_shell_quote_path_for ("/opt/no git/x", false) == "'/opt/no git/x'");
        assert (PathUtil.git_shell_quote_path_for ("/a/it's", false) == "'/a/it'\\''s'");
        assert (PathUtil.git_shell_quote_path_for ("a\\b", false) == "'a\\b'");
        assert (PathUtil.git_shell_quote_path_for ("C:\\Program Files\\NoGit\\bin\\nogit-askpass.exe", true)
                == "'C:/Program Files/NoGit/bin/nogit-askpass.exe'");
        assert (PathUtil.git_shell_quote_path_for ("C:\\Users\\o'brien", true) == "'C:/Users/o'\\''brien'");

        // CSPRNG: fills the buffer, and two draws differ.
        uint8[] a = new uint8[16];
        uint8[] b = new uint8[16];
        assert (PlatformSecurity.random_bytes (a));
        assert (PlatformSecurity.random_bytes (b));
        assert (GLib.Memory.cmp (a, b, 16) != 0);
        uint8[] empty = new uint8[0];
        assert (PlatformSecurity.random_bytes (empty));
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/core_utils/lru_cache", test_lru_cache);
        Test.add_func ("/core_utils/json_store", test_json_store);
        Test.add_func ("/core_utils/debouncer", test_debouncer);
        Test.add_func ("/core_utils/model_equality", test_model_equality);
        Test.add_func ("/core_utils/similarity", test_similarity_and_distinctive);
        Test.add_func ("/core_utils/windows_path_normalize", test_windows_path_normalize);
        Test.add_func ("/core_utils/path_containment", test_path_containment);
        Test.add_func ("/core_utils/windows_local_url", test_windows_local_url);
        Test.add_func ("/core_utils/git_relative_path", test_git_relative_path);
        Test.add_func ("/core_utils/git_shell_quote_and_random", test_git_shell_quote_and_random);

        return Test.run ();
    }
}
