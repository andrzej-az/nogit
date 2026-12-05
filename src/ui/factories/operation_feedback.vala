using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.UI {

    /**
     * Keeps a {@link GLib.SimpleAction}'s enabled state synchronized with a view-model
     * boolean property and optionally disabled while repository writes are busy.
     */
    public class ActionState : GLib.Object {
        public static void bind_enabled (
            GLib.SimpleAction action,
            GLib.Object vm,
            string property_name,
            RepositoryOperations? ops = null
        ) {
            if (ops == null) {
                vm.bind_property (property_name, action, "enabled", GLib.BindingFlags.SYNC_CREATE);
                return;
            }
            var action_ref = new WeakObjectRef (action);
            var vm_ref = new WeakObjectRef (vm);
            var ops_ref = new WeakObjectRef (ops);
            string prop = property_name;

            vm.notify[prop].connect (() => {
                sync_flag (action_ref, vm_ref, prop, ops_ref);
            });
            ops.notify["busy"].connect (() => {
                sync_flag (action_ref, vm_ref, prop, ops_ref);
            });
            sync_flag (action_ref, vm_ref, prop, ops_ref);
        }

        public static void bind_not_busy (GLib.SimpleAction action, RepositoryOperations? ops) {
            if (ops == null) {
                return;
            }
            var action_ref = new WeakObjectRef (action);
            var ops_ref = new WeakObjectRef (ops);
            ops.notify["busy"].connect (() => {
                var a = action_ref.get_obj () as GLib.SimpleAction;
                var o = ops_ref.get_obj () as RepositoryOperations;
                if (a != null && o != null) {
                    a.set_enabled (!o.busy);
                }
            });
            action.set_enabled (!ops.busy);
        }

        private static void sync_flag (
            WeakObjectRef action_ref,
            WeakObjectRef vm_ref,
            string prop,
            WeakObjectRef ops_ref
        ) {
            var a = action_ref.get_obj () as GLib.SimpleAction;
            var v = vm_ref.get_obj ();
            var o = ops_ref.get_obj () as RepositoryOperations;
            if (a == null || v == null) {
                return;
            }
            GLib.Value val = GLib.Value (typeof (bool));
            v.get_property (prop, ref val);
            bool allowed = val.get_boolean () && (o == null || !o.busy);
            a.set_enabled (allowed);
        }
    }

    public delegate void OperationFeedbackTestHook (OpOutcome outcome, string title, string summary, string details);

    internal class FeedbackHookBox : GLib.Object {
        public OperationFeedbackTestHook hook;

        public FeedbackHookBox (owned OperationFeedbackTestHook hook) {
            this.hook = (owned) hook;
        }
    }

    /**
     * Attaches to a window and its {@link RepositoryOperations} to display operation failures
     * once per failure with git's message and an expandable stderr Details view.
     */
    public class OperationFeedback : GLib.Object {
        private static FeedbackHookBox? test_hook = null;

        private WeakWindowRef win_ref;
        private RepositoryOperations operations;
        private ulong finished_sig = 0;
        private ulong destroy_sig = 0;
        private Gtk.Window? active_dialog = null;

        /** Test hook allowing automated UI tests to capture failure alerts without blocking. */
        public static void set_test_hook (owned OperationFeedbackTestHook? hook) {
            test_hook = (hook == null) ? null : new FeedbackHookBox ((owned) hook);
        }

        private OperationFeedback (Gtk.Window window, RepositoryOperations operations) {
            this.win_ref = new WeakWindowRef (window);
            this.operations = operations;
            finished_sig = operations.operation_finished.connect (on_operation_finished);
            destroy_sig = ((Gtk.Widget) window).destroy.connect (on_window_destroy);
        }

        public static OperationFeedback attach (Gtk.Window window, RepositoryOperations operations) {
            var fb = new OperationFeedback (window, operations);
            window.set_data<OperationFeedback> ("nogit-op-feedback", fb);
            return fb;
        }

        public static void detach_from (Gtk.Window window) {
            var fb = window.get_data<OperationFeedback> ("nogit-op-feedback");
            if (fb != null) {
                fb.detach ();
            }
        }

        public void detach () {
            if (finished_sig != 0) {
                operations.disconnect (finished_sig);
                finished_sig = 0;
            }
            var win = win_ref.get_window ();
            if (win != null && destroy_sig != 0) {
                ((Gtk.Widget) win).disconnect (destroy_sig);
                destroy_sig = 0;
                win.set_data<OperationFeedback?> ("nogit-op-feedback", null);
            }
        }

        /** Displays an operation failure dialog (or routes to the test hook) with custom text. */
        public static void show_custom_error (
            Gtk.Window win,
            RepositoryOperations ops,
            OpOutcome outcome,
            string title,
            string summary,
            string details
        ) {
            if (test_hook != null) {
                test_hook.hook (outcome, title, summary, details);
                return;
            }
            var fb = win.get_data<OperationFeedback> ("nogit-op-feedback");
            if (fb != null) {
                fb.show_error_dialog (win, title, summary, details, false, false);
            } else {
                present_error_dialog (win, ops, title, summary, details, false, false, null);
            }
        }

        private void on_window_destroy () {
            detach ();
        }

        private void on_operation_finished (OpOutcome outcome) {
            if (!outcome.failed || outcome.error == null) {
                return;
            }
            if (outcome.is_error_suppressed ()) {
                return;
            }
            var win = win_ref.get_window ();
            if (win == null) {
                return;
            }
            // If multiple windows are attached to the same RepositoryOperations, only show one alert per failure.
            if (outcome.get_data<bool> ("nogit-alert-shown")) {
                return;
            }
            // Prefer the active window when multiple windows share one session.
            var app = win.get_application ();
            var active = app != null ? app.get_active_window () : null;
            var active_fb = (active != null && active != win)
                ? active.get_data<OperationFeedback> ("nogit-op-feedback") : null;
            if (active_fb != null && active_fb.operations == operations) {
                return;   // that window shows the same repository and will show the alert
            }
            outcome.set_data<bool> ("nogit-alert-shown", true);

            string full_err = outcome.error.message ?? "Operation failed";
            string title;
            string summary;
            if (outcome.error is GitError.STASH_CONFLICT) {
                title = "Stash Applied With Conflicts";
                summary = "Conflicts remain in the working tree (the stash was kept). Resolve them in Conflict Solver.";
            } else if (outcome.error is GitError.STASH_UNTRACKED_EXISTS) {
                title = "Untracked Files Not Restored";
                summary = full_err;
            } else {
                title = "%s Failed".printf (outcome.title);
                summary = ErrorMapper.summary_of (full_err);
            }

            if (test_hook != null) {
                test_hook.hook (outcome, title, summary, full_err);
                return;
            }

            bool offer_no_verify = (outcome.error is GitError.HOOK_FAILED)
                && operations.can_retry_commit_without_hooks;
            bool offer_conflict_solver = (outcome.error is GitError.STASH_CONFLICT);
            show_error_dialog (win, title, summary, full_err, offer_no_verify, offer_conflict_solver);
        }

        private void show_error_dialog (
            Gtk.Window parent,
            string title,
            string summary,
            string details,
            bool offer_no_verify = false,
            bool offer_conflict_solver = false
        ) {
            if (active_dialog != null) {
                active_dialog.destroy ();
                active_dialog = null;
            }
            active_dialog = present_error_dialog (
                parent, operations, title, summary, details, offer_no_verify, offer_conflict_solver, this
            );
        }

        private static Gtk.Window present_error_dialog (
            Gtk.Window parent,
            RepositoryOperations operations,
            string title,
            string summary,
            string details,
            bool offer_no_verify,
            bool offer_conflict_solver,
            OperationFeedback? owner
        ) {
            var dlg = new Gtk.Window ();
            dlg.set_title (title);
            dlg.set_transient_for (parent);
            dlg.set_modal (true);
            dlg.set_resizable (true);
            dlg.set_default_size (460, -1);
            dlg.add_css_class ("sg-dialog");

            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            root.set_margin_top (18);
            root.set_margin_bottom (18);
            root.set_margin_start (18);
            root.set_margin_end (18);

            var title_lbl = new Gtk.Label (title);
            title_lbl.set_xalign (0);
            title_lbl.set_wrap (true);
            title_lbl.add_css_class ("sg-section-title");
            root.append (title_lbl);

            var msg_lbl = new Gtk.Label (summary);
            msg_lbl.set_xalign (0);
            msg_lbl.set_wrap (true);
            msg_lbl.set_selectable (true);
            msg_lbl.set_max_width_chars (65);
            root.append (msg_lbl);

            var expander = new Gtk.Expander ("Details");
            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.set_min_content_height (120);
            scrolled.set_max_content_height (260);
            scrolled.set_policy (Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);

            var tv = new Gtk.TextView ();
            tv.set_editable (false);
            tv.set_monospace (true);
            tv.set_wrap_mode (Gtk.WrapMode.WORD_CHAR);
            tv.get_buffer ().set_text (details, -1);
            scrolled.set_child (tv);
            expander.set_child (scrolled);
            root.append (expander);

            var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            btn_row.set_halign (Gtk.Align.END);
            var dlg_ref = new WeakWindowRef (dlg);
            var self_ref = (owner != null) ? new WeakObjectRef (owner) : null;
            var ops_ref = new WeakObjectRef (operations);
            if (offer_no_verify) {
                var retry_btn = new Gtk.Button.with_label ("Commit Without Hooks");
                retry_btn.set_name ("op_feedback_no_verify_btn");
                retry_btn.clicked.connect (() => {
                    var w = dlg_ref.get_window ();
                    if (w != null) {
                        w.destroy ();
                    }
                    var o = ops_ref.get_obj () as RepositoryOperations;
                    if (o != null) {
                        o.retry_commit_without_hooks.begin ();
                    }
                });
                btn_row.append (retry_btn);
            }
            if (offer_conflict_solver) {
                var cs_btn = new Gtk.Button.with_label ("Open Conflict Solver");
                cs_btn.set_name ("op_feedback_conflict_solver_btn");
                var parent_ref = new WeakWindowRef (parent);
                cs_btn.clicked.connect (() => {
                    var w = dlg_ref.get_window ();
                    if (w != null) {
                        w.destroy ();
                    }
                    var p = parent_ref.get_window ();
                    if (p != null) {
                        View.open_from (p, "conflict_solver", false);
                    }
                });
                btn_row.append (cs_btn);
            }
            var close_btn = new Gtk.Button.with_label ("Close");
            close_btn.add_css_class ("suggested-action");
            close_btn.clicked.connect (() => {
                var w = dlg_ref.get_window ();
                if (w != null) {
                    w.destroy ();
                }
            });
            btn_row.append (close_btn);
            root.append (btn_row);

            dlg.set_child (root);
            dlg.set_default_widget (close_btn);
            Escape.close_on_escape (dlg);
            if (self_ref != null) {
                ((Gtk.Widget) dlg).destroy.connect (() => {
                    var fb = self_ref.get_obj () as OperationFeedback;
                    if (fb != null && fb.active_dialog == dlg) {
                        fb.active_dialog = null;
                    }
                });
            }
            dlg.present ();
            return dlg;
        }
    }
}
