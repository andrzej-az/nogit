using NoGit.Core;
using NoGit.ViewModels;

namespace NoGitTests {

    private static CommitFileItem item_at (CommitDialogViewModel vm, uint i) {
        return (CommitFileItem) vm.files.get_item (i);
    }

    /* Regression: in Local Changes mode a file changed only in the index (e.g. newly added)
       showed as "unmodified" (so the view drew the modified icon) instead of its index status. */
    private static void test_commit_dialog_local_mode_uses_index_status () {
        var local = new Gee.ArrayList<StatusEntry> ();
        local.add (new StatusEntry ("new.txt", null, FileStatus.ADDED, FileStatus.UNMODIFIED));
        local.add (new StatusEntry ("src/mod.txt", null, FileStatus.UNMODIFIED, FileStatus.MODIFIED));
        local.add (new StatusEntry ("both.txt", null, FileStatus.ADDED, FileStatus.MODIFIED));
        var staged = new Gee.ArrayList<StatusEntry> ();
        staged.add (local.get (0));
        staged.add (local.get (2));

        var vm = new CommitDialogViewModel (local, staged);
        assert (vm.files.get_n_items () == 3);
        assert (item_at (vm, 0).status == FileStatus.ADDED);
        assert (item_at (vm, 1).status == FileStatus.MODIFIED);
        assert (item_at (vm, 1).name == "mod.txt" && item_at (vm, 1).relative_dir == "src");
        assert (item_at (vm, 2).status == FileStatus.MODIFIED);
        assert (vm.summary_text == "3 files (~3)");

        vm.staged_mode = true;
        assert (vm.files.get_n_items () == 2);
        assert (item_at (vm, 0).status == FileStatus.ADDED);
        assert (item_at (vm, 1).status == FileStatus.ADDED);

        vm.message = "msg";
        assert (vm.can_commit);
        vm.set_all_checked (false);
        assert (!vm.can_commit && vm.summary_text == "0 of 2 files selected");
        vm.dispose_vm ();
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/viewmodels/commit_dialog_local_mode_uses_index_status",
            test_commit_dialog_local_mode_uses_index_status);
        return Test.run ();
    }
}
