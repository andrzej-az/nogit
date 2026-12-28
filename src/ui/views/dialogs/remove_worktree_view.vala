using NoGit.Core;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Remove Worktree dialog (`dialog_remove_worktree` in `dialogs_remove_worktree.ui`) bound
     * to {@link RemoveWorktreeViewModel}: what would be lost (changes, with "Stash them first",
     * and commits no remote has), whether the branch and its remote branch go too, and where
     * this window goes when it shows the worktree being removed. The context's
     * `remove_worktree_path` names the worktree.
     */
    public class RemoveWorktreeDialogView : View {
        public RemoveWorktreeViewModel? view_model { get; private set; }

        protected override void configure () {
            if (context != null && context.session != null) {
                var target = target_for (context.session, context.remove_worktree_path);
                if (target != null) {
                    view_model = new RemoveWorktreeViewModel (context.session, target);
                    view_model.load.begin ();
                }
            }
            configure_remove_worktree_dialog (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        /*
         * The worktree at `path`; without one (the screen on its own), the window's own
         * worktree as the main one, which the dialog shows but cannot remove.
         */
        private static WorktreeSummary? target_for (RepositorySession s, string? path) {
            if (path != null && path != "") {
                return s.worktrees.find_by_path (path);
            }
            var root = s.info.work_tree;
            if (root == null) {
                return null;
            }
            Oid? head = s.head != null ? s.head.oid : null;
            string? branch = (s.head != null && !s.head.detached) ? s.head.branch : null;
            var info = new WorktreeInfo (root, head, branch, true);
            return new WorktreeSummary (info, WorktreeColors.MAIN_COLOR, true, false);
        }

        private const string BUSY_KEY = "nogit-rw-busy";
        private const string VIA_KEY = "nogit-rw-via";

        /* Static on purpose: closures must not capture `this` (see View). */
        internal static void configure_remove_worktree_dialog (Gtk.Builder builder, Gtk.Window window,
                                                               RemoveWorktreeViewModel? vm) {
            ViewHelpers.wire_close_button (builder, "rw_cancel_btn", window);
            if (vm == null) {
                ViewHelpers.wire_close_button (builder, "rw_remove_btn", window);
                return;
            }
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            var b_ref = new WeakObjectRef (builder);
            var t = vm.target;

            var dot = builder.get_object ("rw_dot") as Gtk.Widget;
            if (dot != null) {
                dot.add_css_class ("sg-wt-" + (t.color != "" ? t.color : WorktreeColors.MAIN_COLOR));
            }
            set_label (builder, "rw_title_label", "%s · %s".printf (t.display_name, t.branch_label));
            set_label (builder, "rw_path_label", Format.display_path (t.path));
            var path_label = builder.get_object ("rw_path_label") as Gtk.Widget;
            if (path_label != null) {
                path_label.tooltip_text = t.path;
            }
            var folder_check = builder.get_object ("rw_delete_folder_check") as Gtk.CheckButton;
            if (folder_check != null) {
                /* TRANSLATORS: %s is the worktree's folder name. */
                folder_check.label = _("Delete the folder %s/").printf (t.display_name);
            }
            var branch_check = builder.get_object ("rw_delete_branch_check") as Gtk.CheckButton;
            if (branch_check != null) {
                /* TRANSLATORS: %s is a branch name. */
                branch_check.label = _("Also delete branch %s").printf (t.info.branch ?? "");
                vm.bind_property ("can-delete-branch", branch_check, "visible", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("delete-branch", branch_check, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            var remote_check = builder.get_object ("rw_delete_remote_check") as Gtk.CheckButton;
            if (remote_check != null) {
                vm.bind_property ("delete-remote-branch", remote_check, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                vm.bind_property ("can-delete-remote-branch", remote_check, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            }
            bind_note (vm, builder, "rw_locked_label", "locked-note");
            bind_note (vm, builder, "rw_window_note", "window-note");
            bind_note (vm, builder, "rw_branch_warning", "branch-warning");

            var remove_btn = builder.get_object ("rw_remove_btn") as Gtk.Button;
            if (remove_btn != null) {
                remove_btn.clicked.connect (() => run_remove.begin (vm_ref, win_ref, b_ref));
            }
            var stash_btn = builder.get_object ("rw_stash_btn") as Gtk.Button;
            if (stash_btn != null) {
                stash_btn.clicked.connect (() => run_stash.begin (vm_ref, win_ref, b_ref));
            }
            var cancel = builder.get_object ("rw_cancel_btn") as Gtk.Widget;
            if (cancel != null) {
                window.set_focus (cancel);   // a destructive dialog starts on Cancel
            }

            foreach (unowned string prop in new string[] {
                "loaded", "change-count", "unpushed-count", "unpushed-text", "changes-text", "primary-label",
                "can-delete-remote-branch", "upstream-label"
            }) {
                vm.notify[prop].connect (() => sync (vm_ref, b_ref, win_ref));
            }
            vm.files.items_changed.connect (() => sync_files (vm_ref, b_ref));
            sync (vm_ref, b_ref, win_ref);
            sync_files (vm_ref, b_ref);
        }

        private static void set_label (Gtk.Builder b, string id, string text) {
            var l = b.get_object (id) as Gtk.Label;
            if (l != null) {
                l.label = text;
            }
        }

        /* A label that shows a view-model text and hides while it is empty. */
        private static void bind_note (RemoveWorktreeViewModel vm, Gtk.Builder b, string id, string prop) {
            var l = b.get_object (id) as Gtk.Label;
            if (l == null) {
                return;
            }
            vm.bind_property (prop, l, "label", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property (prop, l, "visible", GLib.BindingFlags.SYNC_CREATE,
                (bd, from, ref to) => { to.set_boolean ((from.get_string () ?? "") != ""); return true; });
        }

        private static void sync (WeakObjectRef vm_ref, WeakObjectRef b_ref, WeakWindowRef win_ref) {
            var v = vm_ref.get_obj () as RemoveWorktreeViewModel;
            var b = b_ref.get_obj () as Gtk.Builder;
            var w = win_ref.get_window ();
            if (v == null || b == null || w == null) {
                return;
            }
            bool busy = w.get_data<bool> (BUSY_KEY);
            var changes_box = b.get_object ("rw_changes_box") as Gtk.Widget;
            if (changes_box != null) {
                changes_box.visible = v.change_count > 0;
            }
            set_label (b, "rw_changes_label", v.changes_text);
            var stash_btn = b.get_object ("rw_stash_btn") as Gtk.Widget;
            if (stash_btn != null) {
                stash_btn.sensitive = !busy && !v.target.is_missing;
            }
            var unpushed_box = b.get_object ("rw_unpushed_box") as Gtk.Widget;
            var icon = b.get_object ("rw_unpushed_icon") as Gtk.Label;
            if (unpushed_box != null && icon != null) {
                unpushed_box.visible = v.unpushed_text != "";
                icon.label = v.unpushed_ok ? "✓" : "⚠";
                icon.remove_css_class (v.unpushed_ok ? "sg-rw-warn" : "sg-rw-ok");
                icon.add_css_class (v.unpushed_ok ? "sg-rw-ok" : "sg-rw-warn");
                set_label (b, "rw_unpushed_label", v.unpushed_text);
            }
            // Nothing is lost when nothing can be removed (the main worktree).
            var loss = b.get_object ("rw_loss_box") as Gtk.Widget;
            if (loss != null) {
                loss.visible = v.can_remove && (v.change_count > 0 || v.unpushed_text != "");
            }
            var folder_check = b.get_object ("rw_delete_folder_check") as Gtk.Widget;
            if (folder_check != null) {
                folder_check.visible = v.can_remove;
            }
            var remote_check = b.get_object ("rw_delete_remote_check") as Gtk.CheckButton;
            if (remote_check != null) {
                remote_check.visible = v.upstream_label != "";
                remote_check.label = v.can_delete_remote_branch
                    /* TRANSLATORS: %s is a remote branch, e.g. origin/feature-x. */
                    ? _("Also delete %s").printf (v.upstream_label)
                    : _("Also delete %s (delete the branch first)").printf (v.upstream_label);
            }
            var remove_btn = b.get_object ("rw_remove_btn") as Gtk.Button;
            if (remove_btn != null) {
                remove_btn.label = v.primary_label;
                remove_btn.sensitive = v.loaded && v.can_remove && !busy;
            }
        }

        private static void sync_files (WeakObjectRef vm_ref, WeakObjectRef b_ref) {
            var v = vm_ref.get_obj () as RemoveWorktreeViewModel;
            var b = b_ref.get_obj () as Gtk.Builder;
            var box = b != null ? b.get_object ("rw_files_box") as Gtk.Box : null;
            if (v == null || box == null) {
                return;
            }
            for (var c = box.get_first_child (); c != null; c = box.get_first_child ()) {
                box.remove (c);
            }
            for (uint i = 0; i < v.files.get_n_items (); i++) {
                var f = (RemoveWorktreeFile) v.files.get_item (i);
                var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
                var letter = new Gtk.Label (f.status);
                letter.add_css_class ("sg-mono");
                letter.add_css_class ("sg-rw-st-" + status_class (f.status));
                var path = new Gtk.Label (f.path);
                path.xalign = 0;
                path.ellipsize = Pango.EllipsizeMode.MIDDLE;
                path.add_css_class ("sg-mono");
                row.append (letter);
                row.append (path);
                box.append (row);
            }
            if (v.more_count > 0) {
                /* TRANSLATORS: after the list of changed files; %d files are not listed. */
                var more = new Gtk.Label (ngettext ("and %d more", "and %d more", (ulong) v.more_count).printf (v.more_count));
                more.xalign = 0;
                more.add_css_class ("sg-muted");
                box.append (more);
            }
        }

        private static string status_class (string letter) {
            switch (letter) {
                case "?": return "untracked";
                case "A": return "added";
                case "D": return "deleted";
                case "U": return "conflict";
                default: return "modified";
            }
        }

        private static void set_busy (WeakObjectRef vm_ref, WeakObjectRef b_ref, WeakWindowRef win_ref, bool busy) {
            var w = win_ref.get_window ();
            if (w != null) {
                w.set_data<bool> (BUSY_KEY, busy);
            }
            sync (vm_ref, b_ref, win_ref);
        }

        private static void show_error (WeakObjectRef b_ref, string message) {
            var b = b_ref.get_obj () as Gtk.Builder;
            var l = b != null ? b.get_object ("rw_error_label") as Gtk.Label : null;
            if (l != null) {
                l.label = message;
                l.visible = message != "";
            }
        }

        private static async void run_stash (WeakObjectRef vm_ref, WeakWindowRef win_ref, WeakObjectRef b_ref) {
            var v = vm_ref.get_obj () as RemoveWorktreeViewModel;
            if (v == null) {
                return;
            }
            set_busy (vm_ref, b_ref, win_ref, true);
            var outcome = yield v.stash_changes ();
            set_busy (vm_ref, b_ref, win_ref, false);
            if (outcome != null && !outcome.ok) {
                show_error (b_ref, _("The changes could not be stashed, so nothing was changed."));
            }
        }

        /*
         * The window that shows this worktree switches to main first; then the worktree, the
         * branch and the remote branch go, in that order. A failure stops there and the dialog
         * says what was done; Remove again resumes.
         */
        private static async void run_remove (WeakObjectRef vm_ref, WeakWindowRef win_ref, WeakObjectRef b_ref) {
            var v = vm_ref.get_obj () as RemoveWorktreeViewModel;
            var w = win_ref.get_window ();
            if (v == null || w == null || !v.can_remove || w.get_data<bool> (BUSY_KEY)) {
                return;
            }
            var parent = w.get_transient_for ();
            show_error (b_ref, "");
            set_busy (vm_ref, b_ref, win_ref, true);
            var via = w.get_data<RepositoryOperations> (VIA_KEY);
            if (v.window_moves_to != "" && parent != null && v.stage == RemoveWorktreeStage.START && via == null) {
                // The navigator does not switch a window under a modal dialog: step aside.
                w.modal = false;
                w.visible = false;
                bool moved = yield RepositorySwitch.request (parent, GLib.File.new_for_path (v.window_moves_to), false);
                w = win_ref.get_window ();
                if (w == null) {
                    return;
                }
                if (!moved) {
                    w.modal = true;
                    w.present ();
                    set_busy (vm_ref, b_ref, win_ref, false);
                    show_error (b_ref, _("This window could not switch to the main worktree, so nothing was removed."));
                    return;
                }
                var pv = View.for_window (parent);
                via = (pv != null && pv.context != null && pv.context.session != null) ? pv.context.session.operations : null;
                w.set_data<RepositoryOperations> (VIA_KEY, via);
            }
            var outcome = yield v.remove (via, false);
            if (outcome != null && !outcome.ok && v.needs_branch_force) {
                var ask_on = (win_ref.get_window () != null && win_ref.get_window ().visible) ? win_ref.get_window () : parent;
                string branch = v.target.info.branch ?? "";
                bool force = yield Confirm.ask (
                    ask_on,
                    _("Delete Unmerged Branch?"),
                    /* TRANSLATORS: %s is a branch name. */
                    _("Branch %s has commits that are not merged into its upstream or the current branch.\n\nDelete it anyway? Its commits can then only be found in the reflog.").printf (branch),
                    _("Delete Branch"),
                    _("Keep Branch")
                );
                if (!force) {
                    v.keep_branch ();
                }
                outcome = yield v.remove (via, force);
            }
            w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            if (outcome == null || outcome.ok) {
                w.close ();
                return;
            }
            w.modal = true;
            w.present ();
            set_busy (vm_ref, b_ref, win_ref, false);
            show_error (b_ref, v.progress_message);
        }
    }
}
