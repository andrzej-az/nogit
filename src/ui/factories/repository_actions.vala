using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Repository → Open…, Clone…, Init… and Add Group…: the same entries in every main window and in
     * the app menus. Opening goes through RepositorySwitch: a main window, including an empty one,
     * shows the repository itself; with no window, a main window opens for it.
     */
    public class RepositoryActions : GLib.Object {

        /* The screens that can show a repository: Standard, Log and Working Tree. */
        public static bool is_main_screen (string? screen_id) {
            return screen_id != null && (screen_id == "log_window" || screen_id == "working_tree_window"
                || screen_id.has_prefix ("standard_"));
        }

        /* Repository → Open…: a folder chooser, then open_path. */
        public static void open_folder (Gtk.Window? parent, AppServices services) {
            var win_ref = parent != null ? new WeakWindowRef (parent) : null;
            var dialog = new Gtk.FileDialog ();
            dialog.set_title (_("Open Repository"));
            dialog.select_folder.begin (parent, null, (o, res) => {
                try {
                    var folder = dialog.select_folder.end (res);
                    string? path = (folder != null) ? folder.get_path () : null;
                    if (path != null) {
                        open_path.begin (win_ref != null ? win_ref.get_window () : null, path, services, false);
                    }
                } catch (GLib.Error e) {
                    // dismissed
                }
            });
        }

        /**
         * Opens the repository at {@link path}. A submodule folder opens the submodule itself and
         * adds it to the repository list (submodules reached from their parent are not listed).
         * If {@link from} is a main window and !{@link new_window}, it switches in place; otherwise
         * a new main window opens. Errors are shown in a dialog.
         */
        public static async void open_path (Gtk.Window? from, string path, AppServices services, bool new_window) {
            var file = GLib.File.new_for_path (path);
            var view = (from != null) ? View.for_window (from) : null;
            // Listed before opening, so the session keeps the entry instead of dropping it as a stray.
            string? sub_root = RepositoryIntake.enclosing_submodule_root (path);
            bool added_sub = false;
            if (sub_root != null) {
                var existing = services.registry.find_by_path (sub_root);
                added_sub = existing == null || !existing.explicit_submodule;
                services.registry.add_submodule (sub_root);
            }
            try {
                if (from != null && is_main_screen (view != null ? view.screen_id : null) && !new_window) {
                    yield RepositorySwitch.request (from, file, false);
                    return;
                }
                ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : View.default_navigator;
                if (nav == null) {
                    return;
                }
                var app = (from != null) ? from.get_application () : null;
                string screen = services.settings.main_window_style.screen_id ();
                var win = yield nav.open_repository_window (screen, file, app);
                win.present ();
            } catch (GLib.Error e) {
                if (added_sub) {
                    services.registry.remove (sub_root);
                }
                ErrorPresenter.present_dialog (from, e, ErrorContext.REPO_OPEN, services.cached_git_version,
                                               _("Open Repository"));
            }
        }

        /* Repository → Init…: a folder chooser, then init_path. */
        public static void init_folder (Gtk.Window? parent, AppServices services) {
            var win_ref = parent != null ? new WeakWindowRef (parent) : null;
            var dialog = new Gtk.FileDialog ();
            dialog.set_title (_("Initialize Git Repository"));
            dialog.select_folder.begin (parent, null, (o, res) => {
                try {
                    var folder = dialog.select_folder.end (res);
                    string? path = (folder != null) ? folder.get_path () : null;
                    if (path != null) {
                        init_path.begin (win_ref != null ? win_ref.get_window () : null, path, services);
                    }
                } catch (GLib.Error e) {
                    // dismissed
                }
            });
        }

        /* Initialises a repository at `path` (asking first when it is inside another), then opens it. */
        public static async void init_path (Gtk.Window? parent, string path, AppServices services) {
            string? enclosing = yield RepositoryIntake.check_inside_repository (services, path);
            bool allow_nested = false;
            if (enclosing != null) {
                if (RepositoryIntake.is_same_path (enclosing, path)) {
                    bool open_existing = yield Confirm.ask (
                        parent,
                        _("Folder Is Already a Repository"),
                        _("\"%s\" is already a Git repository.\n\nOpen the existing repository instead?").printf (path),
                        _("Open Repository"),
                        _("Cancel")
                    );
                    if (open_existing) {
                        yield open_path (parent, path, services, false);
                    }
                    return;
                }
                bool confirmed = yield Confirm.ask (
                    parent,
                    _("Folder Already Inside a Repository"),
                    _("\"%s\" is already inside Git repository \"%s\".\n\nInitialize a nested repository anyway?").printf (
                        path, enclosing
                    ),
                    _("Initialize Anyway"),
                    _("Cancel")
                );
                if (!confirmed) {
                    return;
                }
                allow_nested = true;
            }
            try {
                yield RepositoryIntake.init_repository (services, path, null, allow_nested);
            } catch (GLib.Error e) {
                ErrorPresenter.present_dialog (parent, e, ErrorContext.USER_WRITE, services.cached_git_version,
                                               _("Initialize Repository"));
                return;
            }
            yield open_path (parent, path, services, false);
        }

        /* Repository → Clone…: the clone wizard, as a child of the window it was opened from. */
        public static void clone (Gtk.Window? active_window) {
            if (active_window != null && View.for_window (active_window) != null) {
                View.open_from (active_window, "clone_wizard", true);
                return;
            }
            if (View.default_navigator != null) {
                try {
                    var app = (active_window != null) ? active_window.get_application () : null;
                    var win = View.default_navigator.build_window_for ("clone_wizard", app, null);
                    if (active_window != null) {
                        win.set_transient_for (active_window);
                        win.set_modal (true);
                    }
                    win.present ();
                } catch (GLib.Error e) {
                    GLib.warning ("Failed to open clone wizard: %s", e.message);
                }
            }
        }

        /* Repository → Add Group…: a new top-level group in the registry (the panel shows it). */
        public static void add_group (Gtk.Window? parent, AppServices services) {
            prompt_add_group.begin (parent, services);
        }

        private static async void prompt_add_group (Gtk.Window? parent, AppServices services) {
            var ivm = new InputDialogViewModel (
                _("New Repository Group"),
                _("Group name:"),
                "",
                _("Create")
            );
            bool ok = yield InputDialogView.ask (parent, ivm);
            string name = ivm.value.strip ();
            if (ok && name != "") {
                services.registry.create_group (name);
            }
        }
    }
}
