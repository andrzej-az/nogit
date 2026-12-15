using NoGit.ViewModels;

namespace NoGitTests {

    private static void assert_strv_eq (string[] actual, string[] expected) {
        assert (actual.length == expected.length);
        for (int i = 0; i < expected.length; i++) {
            assert (actual[i] == expected[i]);
        }
    }

    private static void test_normalize_empty_returns_defaults () {
        string[] empty = {};
        string[] defaults = { "pull", "sep:default-1", "stage" };
        assert_strv_eq (ToolbarLayout.normalize (empty, defaults), defaults);

        // An intentionally emptied custom layout encodes a sentinel so it stays empty.
        string[] encoded_empty = ToolbarLayout.encode_saved (empty);
        assert (encoded_empty.length == 1 && encoded_empty[0] == ToolbarLayout.EMPTY_SENTINEL);
        assert (ToolbarLayout.normalize (encoded_empty, defaults).length == 0);
    }

    private static void test_normalize_drops_unknown_and_duplicates () {
        string[] saved = { "pull", "bogus_id", "stage", "pull", "sep:1", "sep:2", "stage" };
        string[] defaults = { "pull" };
        assert_strv_eq (
            ToolbarLayout.normalize (saved, defaults),
            { "pull", "stage", "sep:1", "sep:2" }
        );
    }

    private static void test_normalize_keeps_selected_subset () {
        string[] saved = { "pull", "sep:x", "stage" };
        assert_strv_eq (
            ToolbarLayout.normalize (saved, ToolbarDefaults.CLASSIC),
            { "pull", "sep:x", "stage" }
        );
    }

    private static void test_add_remove_move () {
        string[] base_layout = { "pull", "stage", "push" };

        assert_strv_eq (ToolbarLayout.add (base_layout, "commit"), { "pull", "stage", "push", "commit" });
        assert_strv_eq (ToolbarLayout.add (base_layout, "commit", 1), { "pull", "commit", "stage", "push" });

        assert_strv_eq (ToolbarLayout.remove_at (base_layout, 1), { "pull", "push" });
        assert_strv_eq (ToolbarLayout.remove_at (base_layout, -1), base_layout);
        assert_strv_eq (ToolbarLayout.remove_at (base_layout, 99), base_layout);

        assert_strv_eq (ToolbarLayout.move (base_layout, 0, 2), { "stage", "push", "pull" });
        assert_strv_eq (ToolbarLayout.move (base_layout, 2, 0), { "push", "pull", "stage" });
        assert_strv_eq (ToolbarLayout.move (base_layout, -1, 1), base_layout);
        assert_strv_eq (ToolbarLayout.move (base_layout, 0, 99), base_layout);
    }

    private static void test_spacer_ids_unique () {
        var seen = new Gee.HashSet<string> ();
        for (int i = 0; i < 10; i++) {
            string s = ToolbarLayout.new_separator_id ();
            assert (s.has_prefix (ToolbarLayout.SEPARATOR_PREFIX));
            assert (seen.add (s));

            string g = ToolbarLayout.new_spacer_id ();
            assert (g.has_prefix (ToolbarLayout.SPACER_PREFIX));
            assert (seen.add (g));
        }
    }

    private static void test_catalog_and_defaults () {
        var all = ToolbarCatalog.all ();
        assert (all.size == 27);
        assert (ToolbarCatalog.find ("commit") != null);
        assert (ToolbarCatalog.find ("nonexistent") == null);

        assert (ToolbarDefaults.for_key ("classic").length == ToolbarDefaults.CLASSIC.length);
        assert (ToolbarDefaults.for_key ("standard-history").length == ToolbarDefaults.STANDARD_HISTORY.length);
        assert (ToolbarDefaults.for_key ("standard-local-files").length == ToolbarDefaults.STANDARD_LOCAL_FILES.length);
    }

    private static void test_drop_index_and_move_target () {
        // Unscrolled: row 0 at 0..30. Upper half inserts before it, lower half after it.
        assert (ToolbarLayout.insert_index_for_hit (0, 0.0, 30.0, 5.0, 3) == 0);
        assert (ToolbarLayout.insert_index_for_hit (0, 0.0, 30.0, 20.0, 3) == 1);
        // Scrolled: model row 12 is drawn at 10..40 in viewport coordinates.
        assert (ToolbarLayout.insert_index_for_hit (12, 10.0, 30.0, 15.0, 20) == 12);
        assert (ToolbarLayout.insert_index_for_hit (12, 10.0, 30.0, 35.0, 20) == 13);
        // Lower half of the last row inserts at the end.
        assert (ToolbarLayout.insert_index_for_hit (19, 10.0, 30.0, 35.0, 20) == 20);
        // No row under the pointer (empty area below the rows, or an empty list).
        assert (ToolbarLayout.insert_index_for_hit (-1, 0.0, 0.0, 250.0, 3) == 3);
        assert (ToolbarLayout.insert_index_for_hit (-1, 0.0, 0.0, 50.0, 0) == 0);

        // Dragging down by 1 (from 0 to gap 2) -> target index 1
        assert (ToolbarLayout.move_target_for_drop (0, 2, 4) == 1);
        // Dragging down by several (from 0 to gap 4 at end) -> target index 3
        assert (ToolbarLayout.move_target_for_drop (0, 4, 4) == 3);
        // Dragging up (from 3 to gap 1) -> target index 1
        assert (ToolbarLayout.move_target_for_drop (3, 1, 4) == 1);
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/toolbar_layout/normalize_empty", test_normalize_empty_returns_defaults);
        Test.add_func ("/toolbar_layout/normalize_unknown_and_dups", test_normalize_drops_unknown_and_duplicates);
        Test.add_func ("/toolbar_layout/normalize_subset", test_normalize_keeps_selected_subset);
        Test.add_func ("/toolbar_layout/add_remove_move", test_add_remove_move);
        Test.add_func ("/toolbar_layout/spacer_ids_unique", test_spacer_ids_unique);
        Test.add_func ("/toolbar_layout/catalog_and_defaults", test_catalog_and_defaults);
        Test.add_func ("/toolbar_layout/drop_index_and_move_target", test_drop_index_and_move_target);

        return Test.run ();
    }
}
