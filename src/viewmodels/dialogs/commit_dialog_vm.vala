using NoGit.Fixtures;

namespace NoGit.ViewModels {

    /** One row of the commit dialog's file checklist. */
    public class CommitFileItem : GLib.Object {
        public string name { get; construct; }
        public string relative_dir { get; construct; }
        public string state { get; construct; }
        public string icon_name { get; construct; }
        /** Position in the list (used by the view for alternating row colours). */
        public uint position { get; construct; }
        public bool checked { get; set; }

        public CommitFileItem (CommitDialogFile file, uint position) {
            Object (
                name: file.name,
                relative_dir: file.relative_dir,
                state: file.state,
                icon_name: file.icon_name,
                position: position,
                checked: file.checked
            );
        }
    }

    /**
     * Commit dialog: choose local vs staged changes, pick files, write a message.
     *
     * Commands (insert `actions` as "dialog"): select_all, deselect_all, invert_selection.
     *
     * Stage 1 note: file lists come from fixtures (CommitDialogFile); Stage 5 replaces them with
     * the repository session's status and adds the commit / commit & push commands.
     */
    public class CommitDialogViewModel : ViewModel {
        private Gee.List<CommitDialogFile> local_files;
        private Gee.List<CommitDialogFile> staged_files;
        private bool bulk_update = false;

        /** CommitFileItem rows for the current mode. */
        public GLib.ListStore files { get; private set; }

        /** false: Local Changes, true: Staged Changes. */
        public bool staged_mode { get; set; default = false; }
        public string message { get; set; default = ""; }
        public bool more_options { get; set; default = false; }

        public uint total_count { get; private set; default = 0; }
        public uint checked_count { get; private set; default = 0; }
        /** "8 files (~8)" when all are checked, otherwise "3 of 8 files selected". */
        public string summary_text { get; private set; default = ""; }
        public bool can_commit { get; private set; default = false; }

        public CommitDialogViewModel (Gee.List<CommitDialogFile> local_files, Gee.List<CommitDialogFile> staged_files) {
            this.local_files = local_files;
            this.staged_files = staged_files;
            files = new GLib.ListStore (typeof (CommitFileItem));

            add_command ("select_all").activate.connect (on_select_all);
            add_command ("deselect_all").activate.connect (on_deselect_all);
            add_command ("invert_selection").activate.connect (on_invert_selection);

            notify["staged-mode"].connect (on_mode_changed);
            notify["message"].connect (on_message_changed);
            reload ();
        }

        public void set_all_checked (bool active) {
            bulk_update = true;
            for (uint i = 0; i < files.get_n_items (); i++) {
                ((CommitFileItem) files.get_item (i)).checked = active;
            }
            bulk_update = false;
            recompute ();
        }

        public void invert_selection () {
            bulk_update = true;
            for (uint i = 0; i < files.get_n_items (); i++) {
                var item = (CommitFileItem) files.get_item (i);
                item.checked = !item.checked;
            }
            bulk_update = false;
            recompute ();
        }

        private void reload () {
            for (uint i = 0; i < files.get_n_items (); i++) {
                ((CommitFileItem) files.get_item (i)).notify["checked"].disconnect (on_item_checked);
            }
            var source = staged_mode ? staged_files : local_files;
            var items = new GLib.Object[source.size];
            for (int i = 0; i < source.size; i++) {
                var item = new CommitFileItem (source.get (i), (uint) i);
                item.notify["checked"].connect (on_item_checked);
                items[i] = item;
            }
            files.splice (0, files.get_n_items (), items);
            recompute ();
        }

        private void recompute () {
            uint total = files.get_n_items ();
            uint checked = 0;
            for (uint i = 0; i < total; i++) {
                if (((CommitFileItem) files.get_item (i)).checked) {
                    checked++;
                }
            }
            total_count = total;
            checked_count = checked;
            summary_text = (checked == total)
                ? "%u files (~%u)".printf (total, total)
                : "%u of %u files selected".printf (checked, total);
            can_commit = checked > 0 && message.strip ().length > 0;
        }

        private void on_item_checked () {
            if (!bulk_update) {
                recompute ();
            }
        }

        private void on_mode_changed () {
            reload ();
        }

        private void on_message_changed () {
            recompute ();
        }

        private void on_select_all () {
            set_all_checked (true);
        }

        private void on_deselect_all () {
            set_all_checked (false);
        }

        private void on_invert_selection () {
            invert_selection ();
        }
    }
}
