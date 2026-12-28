using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public delegate string? InputValidator (string value);

    /**
     * Reusable view model for small single-field / message / checkbox modal prompts
     * (Rename Branch, Add Tag, Save Stash, alternate tracking branch name).
     */
    public class InputDialogViewModel : ViewModel {
        public string title { get; set; default = ""; }
        public string banner_subtitle { get; set; default = ""; }
        public string entry_label { get; set; default = ""; }
        public string entry_placeholder { get; set; default = ""; }
        public string value { get; set; default = ""; }
        public string ok_label { get; set; default = ""; }

        /** A second accept button beside OK (e.g. "Add Tag and Push"), hidden when empty. */
        public bool show_alt_ok { get; set; default = false; }
        public string alt_ok_label { get; set; default = ""; }
        public string alt_ok_tooltip { get; set; default = ""; }
        /** Set by the view when the dialog was accepted with the alternate button. */
        public bool accepted_alt { get; set; default = false; }

        public bool show_entry { get; set; default = true; }
        public bool allow_empty_entry { get; set; default = false; }

        public bool show_message { get; set; default = false; }
        public string message_label { get; set; default = ""; }
        public string message { get; set; default = ""; }

        public bool show_check1 { get; set; default = false; }
        public string check1_label { get; set; default = ""; }
        public bool check1_active { get; set; default = false; }

        public bool show_check2 { get; set; default = false; }
        public string check2_label { get; set; default = ""; }
        public bool check2_active { get; set; default = false; }

        public bool has_error { get; private set; default = false; }
        public bool can_accept { get; private set; default = false; }

        private InputValidator? validator = null;

        public InputDialogViewModel (
            string title,
            string? entry_label = null,
            string initial_value = "",
            string? ok_label = null,
            owned InputValidator? validator = null
        ) {
            Object (
                title: title,
                entry_label: entry_label ?? _("Name:"),
                value: initial_value,
                ok_label: ok_label ?? _("OK"),
                message_label: _("Message:")
            );
            this.validator = (owned) validator;
            notify["value"].connect (revalidate);
            notify["show-entry"].connect (revalidate);
            notify["allow-empty-entry"].connect (revalidate);
            revalidate ();
        }

        public void revalidate () {
            if (!show_entry) {
                has_error = false;
                error_message = "";
                can_accept = true;
                return;
            }
            if (value.length == 0) {
                has_error = false;
                error_message = "";
                can_accept = allow_empty_entry;
                return;
            }
            if (validator != null) {
                string? err = validator (value);
                if (err != null) {
                    has_error = true;
                    error_message = err;
                    can_accept = false;
                    return;
                }
            } else if (value.strip ().length == 0 && !allow_empty_entry) {
                has_error = true;
                error_message = _("Value cannot be blank.");
                can_accept = false;
                return;
            }
            has_error = false;
            error_message = "";
            can_accept = true;
        }

        public static InputDialogViewModel for_rename_branch (RepositorySession session, string old_name) {
            return new InputDialogViewModel (
                _("Rename Branch"),
                _("New name:"),
                old_name,
                _("Rename"),
                (val) => {
                    if (val == old_name) {
                        return _("Enter a different name from '%s'.").printf (old_name);
                    }
                    return AddBranchViewModel.validate_new_branch_name (session, val, old_name);
                }
            ) {
                banner_subtitle = _("Rename local branch '%s'").printf (old_name)
            };
        }

        /** The new folder of the worktree at `path` (`git worktree move`). */
        public static InputDialogViewModel for_move_worktree (string path) {
            return new InputDialogViewModel (
                _("Rename or Move Worktree"),
                _("New folder:"),
                path,
                _("Move"),
                (val) => {
                    string v = val.strip ();
                    if (v == path) {
                        return _("Enter a different folder.");
                    }
                    if (!GLib.Path.is_absolute (v)) {
                        return _("Enter the full path of the folder.");
                    }
                    if (GLib.FileUtils.test (v, GLib.FileTest.EXISTS)) {
                        return _("“%s” already exists.").printf (v);
                    }
                    return null;
                }
            ) {
                banner_subtitle = _("Git moves the folder and updates the worktree's records.")
            };
        }

        /** An optional reason for locking worktree `folder` (`git worktree lock`). */
        public static InputDialogViewModel for_lock_worktree (string folder) {
            var vm = new InputDialogViewModel (
                _("Lock Worktree"),
                _("Reason (optional):"),
                "",
                _("Lock")
            ) {
                banner_subtitle = _("A locked worktree is never pruned, moved or removed, for example while “%s” is on a removable disk.").printf (folder),
                entry_placeholder = _("e.g. on the USB disk"),
                allow_empty_entry = true
            };
            return vm;
        }

        public static InputDialogViewModel for_rename_tag (RepositorySession session, string old_name) {
            return new InputDialogViewModel (
                _("Rename Tag"),
                _("New name:"),
                old_name,
                _("Rename"),
                (val) => {
                    if (val == old_name) {
                        return _("Enter a different name from '%s'.").printf (old_name);
                    }
                    return RefNameRules.validate_unique_ref_name (
                        session.refs, RefKind.TAG, "tag", _("Tag"), val, old_name
                    );
                }
            ) {
                banner_subtitle = _("Rename local tag '%s'").printf (old_name)
            };
        }

        public static InputDialogViewModel for_local_branch_name (
            RepositorySession session,
            string remote_branch,
            string suggested_local
        ) {
            return new InputDialogViewModel (
                _("Create Local Tracking Branch"),
                _("Local branch:"),
                suggested_local,
                _("Switch"),
                (val) => AddBranchViewModel.validate_new_branch_name (session, val)
            ) {
                banner_subtitle = _("Branch '%s' already exists. Enter a local name to track %s:").printf (
                    suggested_local, remote_branch
                )
            };
        }

        /** Tag-name + existing tag / folder-collision check used by Add Tag dialog. */
        public static string? validate_new_tag_name (RepositorySession session, string raw) {
            return RefNameRules.validate_unique_ref_name (
                session.refs, RefKind.TAG, "tag", _("Tag"), raw
            );
        }

        public static InputDialogViewModel for_add_tag (
            RepositorySession session,
            Oid? target_commit = null,
            string? target_label = null
        ) {
            string sub = "";
            if (target_commit != null) {
                string short_id = target_commit.short_hex ();
                if (target_label != null && target_label.strip () != "" && target_label.strip () != short_id) {
                    sub = _("Create tag at %s (%s)").printf (target_label.strip (), short_id);
                } else {
                    sub = _("Create tag at %s").printf (short_id);
                }
            } else if (session.head != null && !session.head.unborn && session.head.oid != null) {
                if (!session.head.detached && session.head.branch != null) {
                    sub = _("Create tag at HEAD (%s, %s)").printf (session.head.branch, session.head.oid.short_hex ());
                } else {
                    sub = _("Create tag at HEAD (detached, %s)").printf (session.head.oid.short_hex ());
                }
            } else {
                sub = _("No commits yet — commit first before creating a tag.");
            }
            string? push_remote = RemoteCommands.remote_for_tag (session);
            return new InputDialogViewModel (
                _("Add Tag"),
                _("Tag:"),
                "",
                _("Add Tag"),
                (val) => validate_new_tag_name (session, val)
            ) {
                banner_subtitle = sub,
                show_alt_ok = push_remote != null,
                alt_ok_label = _("Add Tag and Push"),
                alt_ok_tooltip = (push_remote != null) ? _("Create the tag, then push it to '%s'").printf (push_remote) : "",
                entry_placeholder = "v1.0.0",
                show_message = true,
                message_label = _("Message (optional — leaves lightweight tag if empty):")
            };
        }

        public static InputDialogViewModel for_save_stash (RepositorySession session) {
            string sub = (session.head != null && !session.head.detached && session.head.branch != null)
                ? _("Save local changes on branch '%s' into a new stash").printf (session.head.branch)
                : _("Save local changes into a new stash");
            return new InputDialogViewModel (
                _("Save Stash"),
                _("Message:"),
                "",
                _("Save Stash")
            ) {
                banner_subtitle = sub,
                entry_placeholder = _("Optional stash description"),
                allow_empty_entry = true,
                show_check1 = true,
                check1_label = _("Include untracked files"),
                check2_active = false,
                show_check2 = true,
                check2_label = _("Keep staged changes")
            };
        }
    }
}
