using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Installs working-tree repository actions (`repo.stage`, `repo.stage_all`,
     * `repo.unstage`, `repo.discard`, `repo.copy_path`, `repo.stage_view`) on a window
     * and binds their enabled states to {@link WorkingTreeViewModel} and {@link RepositoryOperations}.
     */
    public class WorkingTreeActions : GLib.Object {

        public static void install (
            Gtk.Window window,
            GLib.SimpleActionGroup group,
            WorkingTreeViewModel vm,
            RepositoryOperations? ops,
            Gtk.Stack? mode_stack = null,
            string? required_page = null
        ) {
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            var ops_ref = (ops != null) ? new WeakObjectRef (ops) : null;
            var stack_ref = (mode_stack != null) ? new WeakObjectRef (mode_stack) : null;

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

            var act_copy = new GLib.SimpleAction ("copy_path", null);
            act_copy.activate.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (w == null || v == null) {
                    return;
                }
                var rows = v.selected_rows ();
                if (rows.size == 0) {
                    return;
                }
                var sb = new GLib.StringBuilder ();
                var seen = new Gee.HashSet<string> ();
                foreach (var r in rows) {
                    if (seen.add (r.path)) {
                        if (sb.len > 0) {
                            sb.append_c ('\n');
                        }
                        sb.append (r.path);
                    }
                }
                w.get_clipboard ().set_text (sb.str);
            });
            group.add_action (act_copy);
            bind_gated_flag (act_copy, vm, "can-discard", null, stack_ref, required_page);

            if (group.lookup_action ("stage_view") == null) {
                var act_stage_view = new GLib.SimpleAction ("stage_view", null);
                act_stage_view.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "stage_view", true);
                    }
                });
                group.add_action (act_stage_view);
                if (ops_ref != null) {
                    ActionState.bind_not_busy (act_stage_view, ops);
                }
            }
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
    }
}
