namespace NoGit.ViewModels {

    public enum SwitchVerdictKind {
        /** Switch now. */
        OK,
        /** Switch after the user confirms (for example, an edited amend message would be lost). */
        CONFIRM,
        /** Do not switch in this window: a job is still running on the repository. */
        BLOCKED
    }

    public class SwitchVerdict : GLib.Object {
        public SwitchVerdictKind kind { get; construct; }
        public string title { get; construct; default = ""; }
        public string message { get; construct; default = ""; }

        public SwitchVerdict (SwitchVerdictKind kind, string title = "", string message = "") {
            Object (kind: kind, title: title, message: message);
        }
    }

    /**
     * Decides whether a repository can be switched away from in its window. Pure: the
     * caller passes the state of the old session and the view.
     */
    public class RepositorySwitchGuard : GLib.Object {

        public static SwitchVerdict check (string repo_name,
                                           bool busy,
                                           bool network_busy,
                                           string? operation_title,
                                           bool amend_message_dirty,
                                           bool type_switch = false,
                                           string? unsaved_file = null) {
            if (busy || network_busy) {
                string op = (operation_title != null && operation_title != "")
                    ? operation_title
                    : _("An operation");
                // A window type switch has no "new window" choice: it only waits.
                return new SwitchVerdict (
                    SwitchVerdictKind.BLOCKED,
                    _("Operation in Progress"),
                    type_switch
                        ? _("%s is still running in %s. Wait for it to finish, then choose the window again.")
                            .printf (op, repo_name)
                        : _("%s is still running in %s. Wait for it to finish, or open the other repository in a new window.")
                            .printf (op, repo_name)
                );
            }
            if (unsaved_file != null) {
                return new SwitchVerdict (
                    SwitchVerdictKind.CONFIRM,
                    _("Discard Unsaved Changes?"),
                    _("%s in %s has unsaved edits. They will be discarded.").printf (unsaved_file, repo_name)
                );
            }
            if (amend_message_dirty) {
                return new SwitchVerdict (
                    SwitchVerdictKind.CONFIRM,
                    _("Discard Amend Message?"),
                    _("The amend message in %s has unsaved edits. They will be discarded.").printf (repo_name)
                );
            }
            return new SwitchVerdict (SwitchVerdictKind.OK);
        }
    }
}
