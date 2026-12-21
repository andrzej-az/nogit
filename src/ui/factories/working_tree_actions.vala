using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Installs working-tree repository actions (`repo.stage`, `repo.stage_all`,
     * `repo.unstage`, `repo.discard`, `repo.stage_view`, and the file menu's open, edit, rename,
     * remove, stash, ignore and copy actions) on a window
     * and binds their enabled states to {@link WorkingTreeViewModel} and {@link RepositoryOperations}.
     */
    public class WorkingTreeActions : GLib.Object {

        public static void install (
            ActionContext ctx,
            GLib.SimpleActionGroup group
        ) {
            var vm = ctx.working_tree;
            if (vm == null) {
                return;
            }
            var ops = ctx.session.operations;
            var win_ref = new WeakWindowRef (ctx.window);
            var vm_ref = new WeakObjectRef (vm);
            var stack_ref = (ctx.mode_stack != null) ? new WeakObjectRef (ctx.mode_stack) : null;
            string? required_page = ctx.required_page;

            var act_stage = new GLib.SimpleAction ("stage", null);
            act_stage.activate.connect (() => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (v != null) {
                    v.stage_selected.begin ();
                }
            });
            group.add_action (act_stage);
            bind_gated_flag (act_stage, vm, "can-stage", ops, stack_ref, required_page);

            var act_stage_all = new GLib.SimpleAction ("stage_all", null);
            act_stage_all.activate.connect (() => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (v != null) {
                    v.stage_all.begin ();
                }
            });
            group.add_action (act_stage_all);
            bind_gated_flag (act_stage_all, vm, "can-stage-all", ops, stack_ref, required_page);

            var act_unstage = new GLib.SimpleAction ("unstage", null);
            act_unstage.activate.connect (() => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (v != null) {
                    v.unstage_selected.begin ();
                }
            });
            group.add_action (act_unstage);
            bind_gated_flag (act_unstage, vm, "can-unstage", ops, stack_ref, required_page);

            var act_discard = new GLib.SimpleAction ("discard", null);
            act_discard.activate.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (w != null && v != null) {
                    run_discard_flow.begin (w, v);
                }
            });
            group.add_action (act_discard);
            bind_gated_flag (act_discard, vm, "can-discard", ops, stack_ref, required_page);

            // "Delete" (Local Files): move the selected files to the trash.
            var act_delete = new GLib.SimpleAction ("delete_files", null);
            act_delete.activate.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (w != null && v != null) {
                    run_delete_flow.begin (w, v);
                }
            });
            group.add_action (act_delete);
            bind_gated_flag (act_delete, vm, "can-discard", ops, stack_ref, required_page);

            // Commands refused before running (conflict markers) are explained to the user.
            vm.refused.connect ((title, message) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    Confirm.inform.begin (w, title, message);
                }
            });

            // Greys out file menu items that do not apply (see StatusLists.DISABLED_ACTION).
            var act_disabled = new GLib.SimpleAction ("files_menu_disabled", null);
            act_disabled.set_enabled (false);
            group.add_action (act_disabled);

            add_copy_action (group, "copy_path", SelectedTextKind.RELATIVE_PATH, win_ref, vm, stack_ref, required_page);
            add_copy_action (group, "copy_name", SelectedTextKind.NAME, win_ref, vm, stack_ref, required_page);
            add_copy_action (group, "copy_absolute_path", SelectedTextKind.ABSOLUTE_PATH, win_ref, vm, stack_ref, required_page);

            // File menu actions; each re-checks the selection, as a shortcut can run them too.
            add_file_action (group, "open_file", win_ref, vm, ops, stack_ref, required_page, (w, v) => {
                launch_selected.begin (w, v, false);
            });
            add_file_action (group, "reveal_file", win_ref, vm, ops, stack_ref, required_page, (w, v) => {
                launch_selected.begin (w, v, true);
            });
            add_file_action (group, "edit_file", win_ref, vm, ops, stack_ref, required_page, (w, v) => {
                edit_selected.begin (w, v);
            });
            add_file_action (group, "rename_file", win_ref, vm, ops, stack_ref, required_page, (w, v) => {
                run_rename_flow.begin (w, v);
            });
            add_file_action (group, "remove_files", win_ref, vm, ops, stack_ref, required_page, (w, v) => {
                run_remove_flow.begin (w, v);
            });
            add_file_action (group, "stash_selection", win_ref, vm, ops, stack_ref, required_page, (w, v) => {
                run_stash_selection_flow.begin (w, v);
            });
            add_file_action (group, "ignore_files", win_ref, vm, ops, stack_ref, required_page, (w, v) => {
                run_ignore_flow.begin (w, v);
            });
            add_file_action (group, "file_conflict_solver", win_ref, vm, ops, stack_ref, required_page, (w, v) => {
                var row = v.single_selected ();
                if (row != null && row.is_conflict) {
                    ToolActions.open (w, "conflict_solver", new FileTarget (row.path));
                }
            });

            ActionRegistry.add (group, "stage_view", null, (param) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    View.open_from (w, "stage_view", true);
                }
            }, ops);
        }

        public delegate void FileActionFunc (Gtk.Window win, WorkingTreeViewModel vm);

        private class FileActionBox : GLib.Object {
            public FileActionFunc func;

            public FileActionBox (owned FileActionFunc f) {
                func = (owned) f;
            }
        }

        private static void add_file_action (
            GLib.SimpleActionGroup group,
            string name,
            WeakWindowRef win_ref,
            WorkingTreeViewModel vm,
            RepositoryOperations? ops,
            WeakObjectRef? stack_ref,
            string? required_page,
            owned FileActionFunc func
        ) {
            var vm_ref = new WeakObjectRef (vm);
            var box = new FileActionBox ((owned) func);
            var act = new GLib.SimpleAction (name, null);
            act.activate.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (w != null && v != null) {
                    box.func (w, v);
                }
            });
            group.add_action (act);
            bind_gated_flag (act, vm, "can-discard", ops, stack_ref, required_page);
        }

        private static void add_copy_action (
            GLib.SimpleActionGroup group,
            string name,
            SelectedTextKind kind,
            WeakWindowRef win_ref,
            WorkingTreeViewModel vm,
            WeakObjectRef? stack_ref,
            string? required_page
        ) {
            var vm_ref = new WeakObjectRef (vm);
            var act = new GLib.SimpleAction (name, null);
            act.activate.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (w == null || v == null) {
                    return;
                }
                string text = v.selected_text (kind);
                if (text != "") {
                    w.get_clipboard ().set_text (text);
                }
            });
            group.add_action (act);
            bind_gated_flag (act, vm, "can-discard", null, stack_ref, required_page);
        }

        /* Opens the selected file with its default application, or its folder (`reveal`). */
        private static async void launch_selected (Gtk.Window win, WorkingTreeViewModel vm, bool reveal) {
            var row = vm.single_selected ();
            string? abs = row != null ? vm.absolute_path (row.path) : null;
            if (abs != null) {
                yield launch_path (win, abs, reveal);
            }
        }

        /** Opens the file at `abs`, or with `reveal` shows it in the file manager. */
        public static async void launch_path (Gtk.Window win, string abs, bool reveal) {
            var file = GLib.File.new_for_path (abs);
            if (reveal && !file.query_exists ()) {
                file = file.get_parent () ?? file;   // a deleted file: open the folder it was in
                reveal = false;
            }
            var launcher = new Gtk.FileLauncher (file);
            try {
                if (reveal) {
                    yield launcher.open_containing_folder (win, null);
                } else {
                    yield launcher.launch (win, null);
                }
            } catch (GLib.Error e) {
                if (!(e is Gtk.DialogError.DISMISSED) && !(e is GLib.IOError.CANCELLED)) {
                    yield Confirm.inform (win, reveal ? _("Cannot Reveal File") : _("Cannot Open File"), e.message);
                }
            }
        }

        /* Opens the selected file in the application chosen for editing text. */
        private static async void edit_selected (Gtk.Window win, WorkingTreeViewModel vm) {
            var row = vm.single_selected ();
            string? abs = row != null && !row.is_submodule ? vm.absolute_path (row.path) : null;
            if (abs != null) {
                yield edit_path (win, abs);
            }
        }

        /** Opens the file at `abs` in the application chosen for editing text. */
        public static async void edit_path (Gtk.Window win, string abs) {
            var file = GLib.File.new_for_path (abs);
            if (!file.query_exists ()) {
                return;
            }
            try {
                var app = GLib.AppInfo.get_default_for_type ("text/plain", false);
                if (app != null) {
                    var files = new GLib.List<GLib.File> ();
                    files.append (file);
                    app.launch (files, win.get_display ().get_app_launch_context ());
                    return;
                }
                yield new Gtk.FileLauncher (file).launch (win, null);
            } catch (GLib.Error e) {
                if (!(e is Gtk.DialogError.DISMISSED) && !(e is GLib.IOError.CANCELLED)) {
                    yield Confirm.inform (win, _("Cannot Edit File"), e.message);
                }
            }
        }

        private static async void run_rename_flow (Gtk.Window win, WorkingTreeViewModel vm) {
            var row = vm.single_selected ();
            if (row == null || row.is_submodule || row.is_conflict) {
                return;
            }
            string path = row.path;
            var ivm = new InputDialogViewModel (
                _("Rename %s").printf (row.name), _("New name:"), row.name, _("Rename"),
                (value) => WorkingTreeViewModel.validate_new_name (path, value)
            );
            ivm.banner_subtitle = row.is_untracked
                ? _("The file is renamed on disk.")
                : _("The rename is staged, like git mv.");
            if (!(yield InputDialogView.ask (win, ivm))) {
                return;
            }
            yield vm.rename_selected (ivm.value);
        }

        private static async void run_remove_flow (Gtk.Window win, WorkingTreeViewModel vm) {
            var paths = vm.removable_paths ();
            if (paths.size == 0) {
                return;
            }
            string title = paths.size == 1
                ? _("Remove %s from version control?").printf (GLib.Path.get_basename (paths.get (0)))
                : ngettext ("Remove %d file from version control?", "Remove %d files from version control?", (ulong) paths.size).printf (paths.size);
            var res = yield Confirm.ask_with_option (
                win,
                title,
                DiscardPreview.bullet_list (paths)
                    + _("\n\nThe removal is staged; it takes effect with the next commit."),
                _("Also delete the local files (their changes are lost)"),
                false,
                _("Remove"),
                _("Cancel")
            );
            if (!res.confirmed) {
                return;
            }
            yield vm.remove_selected (!res.option_checked);
        }

        private static async void run_stash_selection_flow (Gtk.Window win, WorkingTreeViewModel vm) {
            int n = vm.selected_rows ().size;
            if (n == 0) {
                return;
            }
            var ivm = new InputDialogViewModel (_("Stash Selection"), _("Message:"), "", _("Stash"));
            ivm.allow_empty_entry = true;
            ivm.entry_placeholder = _("Optional");
            ivm.banner_subtitle = ngettext (
                "Stashes the changes of the selected file; other changes stay.",
                "Stashes the changes of the %d selected files; other changes stay.", (ulong) n
            ).printf (n);
            if (!(yield InputDialogView.ask (win, ivm))) {
                return;
            }
            yield vm.stash_selected (ivm.value);
        }

        private static async void run_ignore_flow (Gtk.Window win, WorkingTreeViewModel vm) {
            if (!vm.selection_all_untracked ()) {
                return;
            }
            var paths = new Gee.ArrayList<string> ();
            foreach (var r in vm.selected_rows ()) {
                paths.add (r.path);
            }
            var by_path = WorkingTreeViewModel.ignore_patterns (paths, IgnoreMode.PATH);
            var by_name = WorkingTreeViewModel.ignore_patterns (paths, IgnoreMode.NAME);
            var by_ext = WorkingTreeViewModel.ignore_patterns (paths, IgnoreMode.EXTENSION);
            string body = _("Add to .gitignore:\n\nThis file only: %s\nThis name anywhere: %s\nThis extension: %s").printf (
                pattern_summary (by_path), pattern_summary (by_name), pattern_summary (by_ext)
            );
            int choice = yield Confirm.choose (
                win,
                paths.size == 1
                    ? _("Ignore %s?").printf (GLib.Path.get_basename (paths.get (0)))
                    : ngettext ("Ignore %d file?", "Ignore %d files?", (ulong) paths.size).printf (paths.size),
                body,
                { _("Cancel"), _("This Extension"), _("This Name"), _("This File Only") },
                3,
                0
            );
            IgnoreMode mode;
            switch (choice) {
                case 1: mode = IgnoreMode.EXTENSION; break;
                case 2: mode = IgnoreMode.NAME; break;
                case 3: mode = IgnoreMode.PATH; break;
                default: return;
            }
            try {
                yield vm.ignore_selected (mode);
            } catch (GLib.Error e) {
                yield Confirm.inform (win, _("Cannot Update .gitignore"), e.message);
            }
        }

        private static string pattern_summary (Gee.List<string> lines) {
            if (lines.size <= 3) {
                return string.joinv (", ", lines.to_array ());
            }
            return _("%s, … (%d patterns)").printf (string.joinv (", ", lines.slice (0, 3).to_array ()), lines.size);
        }

        private static void bind_gated_flag (
            GLib.SimpleAction action,
            WorkingTreeViewModel vm,
            string prop,
            RepositoryOperations? ops,
            WeakObjectRef? stack_ref,
            string? required_page
        ) {
            if (stack_ref == null || required_page == null) {
                ActionState.bind_enabled (action, vm, prop, ops);
                return;
            }
            var act_ref = new WeakObjectRef (action);
            var vm_ref = new WeakObjectRef (vm);
            var ops_ref = (ops != null) ? new WeakObjectRef (ops) : null;
            string page = required_page;
            string property_name = prop;

            vm.notify[property_name].connect (() => {
                sync_gated (act_ref, vm_ref, property_name, ops_ref, stack_ref, page);
            });
            if (ops != null) {
                ops.notify["busy"].connect (() => {
                    sync_gated (act_ref, vm_ref, property_name, ops_ref, stack_ref, page);
                });
            }
            var st = stack_ref.get_obj () as Gtk.Stack;
            if (st != null) {
                st.notify["visible-child-name"].connect (() => {
                    sync_gated (act_ref, vm_ref, property_name, ops_ref, stack_ref, page);
                });
            }
            sync_gated (act_ref, vm_ref, property_name, ops_ref, stack_ref, page);
        }

        private static void sync_gated (
            WeakObjectRef act_ref,
            WeakObjectRef vm_ref,
            string prop,
            WeakObjectRef? ops_ref,
            WeakObjectRef stack_ref,
            string required_page
        ) {
            var a = act_ref.get_obj () as GLib.SimpleAction;
            var v = vm_ref.get_obj () as WorkingTreeViewModel;
            var st = stack_ref.get_obj () as Gtk.Stack;
            var o = ops_ref != null ? ops_ref.get_obj () as RepositoryOperations : null;
            if (a == null || v == null) {
                return;
            }
            bool on_page = st == null || (st.get_visible_child_name () ?? "") == required_page;
            GLib.Value val = GLib.Value (typeof (bool));
            v.get_property (prop, ref val);
            bool allowed = on_page && val.get_boolean () && (o == null || !o.busy);
            a.set_enabled (allowed);
        }

        private static async void run_delete_flow (Gtk.Window win, WorkingTreeViewModel vm) {
            var preview = vm.describe_discard ();
            if (preview == null) {
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                preview.paths.size == 1
                    ? _("Move %s to the trash?").printf (GLib.Path.get_basename (preview.paths.get (0)))
                    : ngettext ("Move %d file to the trash?", "Move %d files to the trash?", (ulong) preview.paths.size).printf (preview.paths.size),
                preview.summary_body () + _("\n\nTracked files then show as deleted; Discard brings them back."),
                _("Move to Trash"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            var result = yield vm.trash_selected (true);
            yield finish_trash_result (win, vm, result);
        }

        /* Asks about the files the trash refused (only those), then reports failures. */
        private static async void finish_trash_result (Gtk.Window win, WorkingTreeViewModel vm, DiscardResult first) {
            var result = first;
            if (result.outcome == DiscardOutcome.NEEDS_PERMANENT_CONFIRM) {
                var refused = result.refused_paths;
                bool perm = yield Confirm.ask (
                    win,
                    refused.size == 1
                        ? _("Delete %s permanently?").printf (GLib.Path.get_basename (refused[0]))
                        : ngettext ("Delete %d file permanently?", "Delete %d files permanently?", (ulong) refused.size).printf (refused.size),
                    _("The trash is not available for:\n") + DiscardPreview.bullet_list (refused)
                        + _("\n\nThey cannot be recovered after deleting."),
                    _("Delete Permanently"),
                    _("Keep Files")
                );
                if (perm) {
                    result = yield vm.delete_refused (refused);
                }
            }
            if (result.outcome == DiscardOutcome.FAILED && !result.already_reported) {
                yield Confirm.inform (win, _("Discard Failed"), result.message ?? _("The files could not be discarded."));
            }
        }

        private static async void run_discard_flow (Gtk.Window win, WorkingTreeViewModel vm) {
            var preview = vm.describe_discard ();
            if (preview == null) {
                return;
            }
            if (preview.has_submodules) {
                if (preview.has_regular_files) {
                    yield Confirm.inform (
                        win,
                        _("Cannot Discard Mixed Selection"),
                        _("Submodules and regular files cannot be discarded together. Select submodule entries separately.")
                    );
                    return;
                }
                yield run_submodule_discard_flow (win, vm, preview.submodule_paths);
                return;
            }
            string title = preview.paths.size == 1
                ? _("Discard changes to %s?").printf (GLib.Path.get_basename (preview.paths.get (0)))
                : ngettext ("Discard changes to %d file?", "Discard changes to %d files?", (ulong) preview.paths.size).printf (preview.paths.size);
            string body = preview.summary_body ();

            bool include_staged = false;
            if (preview.has_tracked) {
                var res = yield Confirm.ask_with_option (
                    win,
                    title,
                    body,
                    _("Also discard staged changes"),
                    preview.has_staged,
                    "Discard",
                    "Cancel"
                );
                if (!res.confirmed) {
                    return;
                }
                include_staged = res.option_checked;
            } else {
                bool ok = yield Confirm.ask (
                    win,
                    title,
                    body + _("\n\nUntracked files will be moved to the trash."),
                    _("Move to Trash"),
                    _("Cancel")
                );
                if (!ok) {
                    return;
                }
            }

            // Only the files the trash refused are asked about: the rest are already in the trash.
            var result = yield vm.discard_selected (true, include_staged);
            yield finish_trash_result (win, vm, result);
        }

        private static async void run_submodule_discard_flow (
            Gtk.Window win,
            WorkingTreeViewModel vm,
            Gee.List<string> sub_paths
        ) {
            bool has_pointer_change = false;
            bool has_dirty_content = false;
            var staged_paths = new Gee.ArrayList<string> ();
            var unique_paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (var r in vm.selected_rows ()) {
                if (r.staged) {
                    has_pointer_change = true;
                    if (!staged_paths.contains (r.path)) {
                        staged_paths.add (r.path);
                    }
                }
                if ((r.entry.submodule_flags != null && r.entry.submodule_flags.new_commits)
                    || r.entry.worktree_status == FileStatus.DELETED) {
                    has_pointer_change = true;
                }
                if (r.entry.submodule_flags != null
                    && (r.entry.submodule_flags.modified || r.entry.submodule_flags.untracked)) {
                    has_dirty_content = true;
                }
                if (!seen.contains (r.path)) {
                    seen.add (r.path);
                    unique_paths.add (r.path);
                }
            }
            string first_sub = unique_paths.size > 0 ? unique_paths.get (0)
                : (sub_paths.size > 0 ? sub_paths.get (0) : "");

            if (!has_pointer_change && has_dirty_content && unique_paths.size == 1 && vm.session.info.work_tree != null) {
                string sub_dir = GLib.Path.build_filename (vm.session.info.work_tree.get_path () ?? "", first_sub);
                bool open_ok = yield Confirm.ask (
                    win,
                    _("Modified Content in Submodule"),
                    _("Submodule '%s' has uncommitted changes inside its working tree. Open the submodule to review or discard them?").printf (first_sub),
                    _("Open Submodule"),
                    _("Cancel")
                );
                if (open_ok) {
                    var view = View.for_window (win);
                    ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : View.default_navigator;
                    if (nav != null) {
                        string sid = (view != null && view.screen_id != "") ? view.screen_id : "working_tree_window";
                        try {
                            var sub_win = yield nav.open_repository_window (
                                sid, GLib.File.new_for_path (sub_dir), win.get_application ()
                            );
                            sub_win.present ();
                        } catch (GLib.Error e) {
                        }
                    }
                }
                return;
            }

            var win_ref = new WeakWindowRef (win);
            string[] target_arr = (unique_paths.size > 0) ? unique_paths.to_array () : sub_paths.to_array ();
            bool has_staged = staged_paths.size > 0;
            Oid? target_oid = (target_arr.length == 1 && first_sub != "")
                ? yield SubmoduleCommands.resolve_discard_target_oid (vm.session, first_sub, has_staged)
                : null;
            string commit_desc = (target_oid != null) ? ((Oid) target_oid).short_hex (7) : _("HEAD");
            string title = (target_arr.length == 1)
                ? _("Update Submodule '%s' to Recorded Commit?").printf (first_sub)
                : _("Update %d Submodules to Recorded Commits?").printf (target_arr.length);
            string body;
            if (target_arr.length == 1) {
                body = has_staged
                    ? _("Unstage the pointer change on '%s' and check out %s inside the submodule?").printf (first_sub, commit_desc)
                    : _("Discard pointer change on '%s' and check out %s inside the submodule?").printf (first_sub, commit_desc);
            } else {
                body = has_staged
                    ? _("Unstage staged submodule pointer changes and check out the recorded commits in %d submodules?").printf (target_arr.length)
                    : _("Check out the recorded commits in %d selected submodules?").printf (target_arr.length);
            }

            var w_ask = win_ref.get_window ();
            if (w_ask == null) {
                return;
            }
            bool ok_discard = yield Confirm.ask (w_ask, title, body, _("Update to Recorded Commit"), _("Cancel"));
            if (!ok_discard) {
                return;
            }
            if (has_staged && vm.session.operations != null) {
                var unstage_out = yield vm.session.operations.unstage (staged_paths);
                if (!unstage_out.ok) {
                    return;
                }
                yield vm.session.refresh_now (RefreshScope.SUBMODULES | RefreshScope.STATUS);
            }

            var w_after = win_ref.get_window ();
            var view = w_after != null ? View.for_window (w_after) : null;
            var srv = view != null && view.context != null ? view.context.services : null;
            var req = new SubmoduleUpdateRequest () {
                paths = target_arr,
                init = false,
                recursive = true,
                mode = SubmoduleUpdateMode.RECORDED
            };
            yield SubmoduleActions.update_with_guard (w_after, srv, vm.session, req);
        }
    }
}
