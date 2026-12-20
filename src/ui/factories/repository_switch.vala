using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * The one entry point for "show this repository": the Repositories panel, Select
     * Repository and the Standard window's repository button all come here. The window keeps
     * its identity; a job still running on the old repository blocks the switch, and an edited
     * amend message asks first.
     */
    public class RepositorySwitch : GLib.Object {

        /** Returns true when the window (or a new window) now shows `repository`. */
        public static async bool request (Gtk.Window window, GLib.File repository, bool new_window) {
            var view = View.for_window (window);
            ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : View.default_navigator;
            if (nav == null || view == null || view.context == null) {
                return false;
            }
            var app = window.get_application ();
            string repo_name = GLib.Path.get_basename (repository.get_path () ?? repository.get_uri ());

            if (new_window) {
                return yield open_in_new_window (nav, window, repository, view.screen_id, app);
            }

            if (view.context.session != null) {
                var ops = view.context.session.operations;
                var verdict = RepositorySwitchGuard.check (
                    repo_name,
                    ops != null && ops.busy,
                    ops != null && ops.network_busy,
                    ops != null ? ops.current_operation_title : null,
                    view.has_unsaved_edits (),
                    false,
                    view.unsaved_file_name ()
                );
                if (verdict.kind == SwitchVerdictKind.BLOCKED) {
                    int choice = yield Confirm.choose (
                        window, verdict.title, verdict.message,
                        { _("Open in New Window"), _("Cancel") }, 1, 1
                    );
                    if (choice == 0) {
                        return yield open_in_new_window (nav, window, repository, view.screen_id, app);
                    }
                    return false;
                }
                if (verdict.kind == SwitchVerdictKind.CONFIRM) {
                    bool ok = yield Confirm.ask (window, verdict.title, verdict.message,
                                                 _("Discard and Switch"), _("Cancel"));
                    if (!ok) {
                        return false;
                    }
                }
            }

            string? git_ver = view.context.services != null ? view.context.services.cached_git_version : null;

            try {
                yield nav.switch_repository (window, repository, app);
                return true;
            } catch (GLib.Error e) {
                ErrorPresenter.present_dialog (window, e, ErrorContext.REPO_OPEN, git_ver, _("Open Repository"));
                return false;
            }
        }

        /**
         * Shows the window's repository as another main window type (Standard, Log or Working Tree)
         * in the same window. A running job or an edited amend message is handled as for
         * a repository switch, without the "new window" choice.
         */
        public static async bool request_screen (Gtk.Window window, string screen_id) {
            var view = View.for_window (window);
            ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : View.default_navigator;
            if (nav == null || view == null || view.context == null) {
                return false;
            }
            if (view.screen_id == screen_id) {
                window.present ();
                return true;
            }
            var session = view.context.session;
            if (session != null) {
                var ops = session.operations;
                var root = session.info.work_tree ?? session.info.git_dir;
                string repo_name = GLib.Path.get_basename (root.get_path () ?? "");
                var verdict = RepositorySwitchGuard.check (
                    repo_name,
                    ops != null && ops.busy,
                    ops != null && ops.network_busy,
                    ops != null ? ops.current_operation_title : null,
                    view.has_unsaved_edits (),
                    true,
                    view.unsaved_file_name ()
                );
                if (verdict.kind == SwitchVerdictKind.BLOCKED) {
                    yield Confirm.inform (window, verdict.title, verdict.message);
                    return false;
                }
                if (verdict.kind == SwitchVerdictKind.CONFIRM) {
                    bool ok = yield Confirm.ask (window, verdict.title, verdict.message,
                                                 _("Discard and Switch"), _("Cancel"));
                    if (!ok) {
                        return false;
                    }
                }
            }
            try {
                nav.switch_screen (window, screen_id);
                return true;
            } catch (GLib.Error e) {
                yield Confirm.inform (window, _("Unable to Switch Window"), e.message);
                return false;
            }
        }

        private static async bool open_in_new_window (ScreenNavigator nav, Gtk.Window from,
                                                      GLib.File repository, string screen_id,
                                                      Gtk.Application? app) {
            string screen = (screen_id.has_prefix ("standard_") || screen_id == "log_window"
                             || screen_id == "working_tree_window") ? screen_id : "log_window";
            try {
                var win = yield nav.open_repository_window (screen, repository, app);
                win.present ();
                return true;
            } catch (GLib.Error e) {
                yield Confirm.inform (from, _("Unable to Open Repository"), e.message);
                return false;
            }
        }
    }
}
