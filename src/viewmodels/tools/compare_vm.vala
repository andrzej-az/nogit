using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Compare editor (read side): a commit's file against its first parent, or a working-tree
     * file against HEAD. The diff itself is a ChangesPanelViewModel; this adds the titles and
     * the change summary.
     */
    public class CompareViewModel : RepositoryViewModel {
        public FileTarget? target { get; construct; }
        public ChangesPanelViewModel changes { get; private set; }
        public string window_title { get; private set; default = "Compare"; }
        /** "HEAD: 1a2b3c4d" / "Parent of 1a2b3c4d". */
        public string left_title { get; private set; default = ""; }
        /** "Working Tree" / "Commit 1a2b3c4d". */
        public string right_title { get; private set; default = ""; }
        public string path_text { get; private set; default = ""; }
        /** "3 changes (+3 ~3)", "No changes". */
        public string summary_text { get; private set; default = ""; }
        /** "name · HEAD (1a2b3c4d) vs. Working Tree". */
        public string status_text { get; private set; default = ""; }

        public CompareViewModel (RepositorySession session, SettingsService settings, FileTarget? target) {
            Object (session: session, target: target);
            changes = new ChangesPanelViewModel (session, settings);
            changes.diff_changed.connect (on_diff_changed);
            update_titles ();
            changes.show_target (target);
        }

        public override void dispose_vm () {
            changes.diff_changed.disconnect (on_diff_changed);
            changes.dispose_vm ();
            base.dispose_vm ();
        }

        protected override void on_head_changed () {
            update_titles ();
            changes.show_target (target);
        }

        protected override void on_status_changed () {
            if (target != null && target.is_working_tree) {
                changes.show_target (target);
            }
        }

        private void update_titles () {
            if (target == null) {
                window_title = "Compare";
                left_title = "";
                right_title = "";
                path_text = "";
                status_text = "No file selected";
                return;
            }
            window_title = "Compare — " + target.name;
            path_text = target.path;
            if (target.commit != null) {
                string id = target.commit.short_hex ();
                left_title = "Parent of " + id;
                right_title = "Commit " + id;
                status_text = "%s · %s^ vs. %s".printf (target.name, id, id);
            } else {
                string head = (session.head != null && session.head.oid != null) ? session.head.oid.short_hex () : "";
                left_title = target.untracked ? "HEAD (not tracked)" : "HEAD: " + head;
                right_title = "Working Tree";
                status_text = "%s · HEAD (%s) vs. Working Tree".printf (target.name, head);
            }
        }

        private void on_diff_changed () {
            int n = changes.blocks.size;
            if (changes.notice != null && n == 0) {
                summary_text = changes.notice;
            } else if (n == 0) {
                summary_text = "No changes";
            } else {
                summary_text = "%d %s (%s)".printf (n, n == 1 ? "change" : "changes", changes.stats_text);
            }
        }
    }
}
