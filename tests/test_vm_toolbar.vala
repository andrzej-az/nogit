using NoGit.ViewModels;

namespace NoGitTests {

    private static int find_available_index (ConfigureToolbarViewModel vm, string id) {
        uint n = vm.available.get_n_items ();
        for (uint i = 0; i < n; i++) {
            var row = vm.available.get_item (i) as ToolbarListRow;
            if (row != null && row.id == id) {
                return (int) i;
            }
        }
        return -1;
    }

    private static void test_initial_lists_and_spacers () {
        string[] saved = { "pull", "sep:1", "stage" };
        var vm = new ConfigureToolbarViewModel ("classic", ToolbarDefaults.CLASSIC, saved, true);

        assert (vm.selected.get_n_items () == 3);
        assert (((ToolbarListRow) vm.selected.get_item (0)).id == "pull");
        assert (((ToolbarListRow) vm.selected.get_item (1)).id == "sep:1");
        assert (((ToolbarListRow) vm.selected.get_item (1)).is_separator);
        assert (((ToolbarListRow) vm.selected.get_item (2)).id == "stage");

        // Available excludes selected catalog ids
        assert (find_available_index (vm, "pull") == -1);
        assert (find_available_index (vm, "stage") == -1);
        assert (find_available_index (vm, "commit") >= 0);

        // Spacers sit at the bottom of Available
        uint n = vm.available.get_n_items ();
        assert (n == (uint) (ToolbarCatalog.all ().size - 2 + 2));
        assert (((ToolbarListRow) vm.available.get_item (n - 2)).id == ConfigureToolbarViewModel.AVAIL_SEPARATOR_ID);
        assert (((ToolbarListRow) vm.available.get_item (n - 1)).id == ConfigureToolbarViewModel.AVAIL_SPACER_ID);
    }

    private static void test_add_catalog_item_and_spacer () {
        string[] saved = { "pull", "stage" };
        var vm = new ConfigureToolbarViewModel ("classic", ToolbarDefaults.CLASSIC, saved, true);
        int signals = 0;
        vm.changed.connect (() => { signals++; });

        int commit_idx = find_available_index (vm, "commit");
        assert (commit_idx >= 0);
        vm.add_from_available ((uint) commit_idx, 1);

        assert (signals == 1);
        assert (find_available_index (vm, "commit") == -1);
        string[] lay = vm.layout ();
        assert (lay.length == 3);
        assert (lay[0] == "pull");
        assert (lay[1] == "commit");
        assert (lay[2] == "stage");

        // Add separator from Available: Selected gains a new sep: id, Available keeps spacers
        int sep_idx = find_available_index (vm, ConfigureToolbarViewModel.AVAIL_SEPARATOR_ID);
        assert (sep_idx >= 0);
        vm.add_from_available ((uint) sep_idx);
        lay = vm.layout ();
        assert (lay.length == 4);
        assert (ToolbarLayout.is_separator_id (lay[3]));
        assert (find_available_index (vm, ConfigureToolbarViewModel.AVAIL_SEPARATOR_ID) >= 0);
    }

    private static void test_remove_and_move_and_reset () {
        string[] saved = { "pull", "commit", "stage", "push" };
        var vm = new ConfigureToolbarViewModel ("classic", ToolbarDefaults.CLASSIC, saved, false);

        // Remove "commit" -> returns to Available in catalog order (after "push")
        vm.remove_selected (1);
        assert (vm.layout ().length == 3);
        assert (vm.layout ()[0] == "pull");
        assert (vm.layout ()[1] == "stage");
        assert (vm.layout ()[2] == "push");
        int commit_idx = find_available_index (vm, "commit");
        int branch_idx = find_available_index (vm, "branch");
        assert (commit_idx >= 0 && branch_idx > commit_idx);

        // Move down by 1 and by several slots, then back up
        vm.move_selected (0, 1);
        assert (vm.layout ()[0] == "stage");
        assert (vm.layout ()[1] == "pull");
        vm.move_selected (0, 2);
        assert (vm.layout ()[0] == "pull");
        assert (vm.layout ()[1] == "push");
        assert (vm.layout ()[2] == "stage");
        vm.move_selected (2, 0);
        assert (vm.layout ()[0] == "stage");

        // Removing all items yields an empty layout (not defaults)
        vm.remove_selected (0);
        vm.remove_selected (0);
        vm.remove_selected (0);
        assert (vm.layout ().length == 0);
        assert (vm.selected.get_n_items () == 0);

        // Reset to default
        vm.reset_to_default ();
        assert (vm.show_text == true);
        assert (vm.layout ().length == ToolbarDefaults.CLASSIC.length);
        assert (vm.layout ()[0] == ToolbarDefaults.CLASSIC[0]);
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/vm_toolbar/initial_lists_and_spacers", test_initial_lists_and_spacers);
        Test.add_func ("/vm_toolbar/add_catalog_item_and_spacer", test_add_catalog_item_and_spacer);
        Test.add_func ("/vm_toolbar/remove_and_move_and_reset", test_remove_and_move_and_reset);

        return Test.run ();
    }
}
