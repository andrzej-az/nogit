using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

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
        private WeakWindowRef? active_dialog_ref = null;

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

            string full_err = outcome.error.message ?? _("Operation failed");
            string redacted_full = ErrorMapper.redact_text (full_err);
            string title;
            string summary;
            string details = redacted_full;
            PresentedError? pres = null;
            RemoteFailureExplanation? expl = null;
            if (outcome.error is GitError.STASH_CONFLICT) {
                if (outcome.pull_result != null && outcome.pull_result.status == PullStatus.AUTOSTASH_CONFLICT) {
                    title = _("Pulled With Conflicts");
                    summary = outcome.pull_result.summary;
                } else {
                    title = _("Stash Applied With Conflicts");
                    summary = _("Conflicts remain in the working tree (the stash was kept). Resolve them in Conflict Solver.");
                }
            } else if (outcome.error is GitError.STASH_UNTRACKED_EXISTS) {
                title = _("Untracked Files Not Restored");
                summary = redacted_full;
            } else {
                expl = RemoteCommands.explain_failure (outcome, operations.session);
                if (expl != null) {
                    title = expl.title;
                    summary = expl.message;
                    if (expl.details_note != null && expl.details_note != "") {
                        summary = "%s\n\n%s".printf (summary, expl.details_note);
                    }
                } else {
                    pres = ErrorPresenter.describe (outcome.error, ErrorContext.USER_WRITE, null, outcome.title);
                    title = pres.title;
                    summary = pres.message;
                    details = pres.copy_text;
                }
            }
            if (outcome.context_note != null && outcome.context_note != "") {
                summary = "%s\n\n%s".printf (outcome.context_note, summary);
            }

            if (test_hook != null) {
                test_hook.hook (outcome, title, summary, details);
                return;
            }

            bool offer_no_verify = (outcome.error is GitError.HOOK_FAILED)
                && operations.can_retry_commit_without_hooks;
            bool offer_conflict_solver = (outcome.error is GitError.STASH_CONFLICT);
            bool offer_rebuild_index = (pres != null && pres.action_kind == PresentedActionKind.REBUILD_INDEX);
            show_error_dialog (win, title, summary, details, offer_no_verify, offer_conflict_solver, expl, outcome, offer_rebuild_index);
        }

        public static Gtk.Window? active_error_dialog_of (Gtk.Window win) {
            var fb = win.get_data<OperationFeedback> ("nogit-op-feedback");
            return (fb != null && fb.active_dialog_ref != null) ? fb.active_dialog_ref.get_window () : null;
        }

        private void show_error_dialog (
            Gtk.Window parent,
            string title,
            string summary,
            string details,
            bool offer_no_verify = false,
            bool offer_conflict_solver = false,
            RemoteFailureExplanation? remote_expl = null,
            OpOutcome? outcome = null,
            bool offer_rebuild_index = false
        ) {
            var prev = (active_dialog_ref != null) ? active_dialog_ref.get_window () : null;
            active_dialog_ref = null;
            if (prev != null) {
                prev.destroy ();
            }
            var dlg = present_error_dialog (
                parent, operations, title, summary, details, offer_no_verify, offer_conflict_solver, this, remote_expl, outcome, offer_rebuild_index
            );
            active_dialog_ref = new WeakWindowRef (dlg);
        }

        private static void dismiss_dialog (WeakWindowRef dlg_ref, WeakObjectRef? self_ref) {
            var w = dlg_ref.get_window ();
            if (self_ref != null) {
                var fb = self_ref.get_obj () as OperationFeedback;
                var cur = (fb != null && fb.active_dialog_ref != null) ? fb.active_dialog_ref.get_window () : null;
                if (fb != null && (cur == null || cur == w)) {
                    fb.active_dialog_ref = null;
                }
            }
            if (w != null) {
                w.destroy ();
            }
        }

        private static string remote_action_widget_name (RemoteErrorActionKind kind) {
            switch (kind) {
                case RemoteErrorActionKind.TRY_AGAIN: return "op_feedback_remote_btn_try_again";
                case RemoteErrorActionKind.RETRY: return "op_feedback_remote_btn_retry";
                case RemoteErrorActionKind.PULL_AND_PUSH: return "op_feedback_remote_btn_pull_and_push";
                case RemoteErrorActionKind.FORCE_PUSH: return "op_feedback_remote_btn_force_push";
                case RemoteErrorActionKind.FETCH: return "op_feedback_remote_btn_fetch";
                case RemoteErrorActionKind.EDIT_REMOTE: return "op_feedback_remote_btn_edit_remote";
                case RemoteErrorActionKind.PUSH_SET_UPSTREAM: return "op_feedback_remote_btn_push_set_upstream";
                default: return "op_feedback_remote_btn";
            }
        }

        private static Gtk.Window present_error_dialog (
            Gtk.Window parent,
            RepositoryOperations operations,
            string title,
            string summary,
            string details,
            bool offer_no_verify,
            bool offer_conflict_solver,
            OperationFeedback? owner,
            RemoteFailureExplanation? remote_expl = null,
            OpOutcome? outcome = null,
            bool offer_rebuild_index = false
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

            var expander = new Gtk.Expander (_("Details"));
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
                var retry_btn = new Gtk.Button.with_label (_("Commit Without Hooks"));
                retry_btn.set_name ("op_feedback_no_verify_btn");
                retry_btn.clicked.connect (() => {
                    dismiss_dialog (dlg_ref, self_ref);
                    var o = ops_ref.get_obj () as RepositoryOperations;
                    if (o != null) {
                        o.retry_commit_without_hooks.begin ();
                    }
                });
                btn_row.append (retry_btn);
            }
            if (offer_conflict_solver) {
                var cs_btn = new Gtk.Button.with_label (_("Open Conflict Solver"));
                cs_btn.set_name ("op_feedback_conflict_solver_btn");
                var parent_ref = new WeakWindowRef (parent);
                cs_btn.clicked.connect (() => {
                    dismiss_dialog (dlg_ref, self_ref);
                    var p = parent_ref.get_window ();
                    if (p != null) {
                        View.open_from (p, "conflict_solver", false);
                    }
                });
                btn_row.append (cs_btn);
            }
            if (remote_expl != null && remote_expl.actions.size > 0 && outcome != null) {
                var parent_ref = new WeakWindowRef (parent);
                dlg.set_data<OpOutcome> ("nogit-op-outcome", outcome);
                foreach (var act in remote_expl.actions) {
                    var btn = new Gtk.Button.with_label (act.label);
                    btn.set_name (remote_action_widget_name (act.kind));
                    if (act.destructive) {
                        btn.add_css_class ("destructive-action");
                    }
                    RemoteErrorActionKind act_kind = act.kind;
                    btn.clicked.connect (() => {
                        var w = dlg_ref.get_window ();
                        var out_obj = (w != null) ? w.get_data<OpOutcome> ("nogit-op-outcome") : null;
                        dismiss_dialog (dlg_ref, self_ref);
                        var p = parent_ref.get_window ();
                        var o = ops_ref.get_obj () as RepositoryOperations;
                        var sess = (o != null) ? o.session : null;
                        if (p != null && sess != null && out_obj != null) {
                            var pv = View.for_window (p);
                            SettingsService? settings = (pv != null && pv.context != null && pv.context.services != null)
                                ? pv.context.services.settings : null;
                            RemoteActions.execute_error_action.begin (p, sess, settings, act_kind, out_obj);
                        }
                    });
                    btn_row.append (btn);
                }
            }
            var copy_btn = new Gtk.Button.with_label (_("Copy Details"));
            copy_btn.set_name ("op_feedback_copy_btn");
            string copy_payload = details;
            copy_btn.clicked.connect (() => {
                ErrorPresenter.copy_to_clipboard (copy_payload);
            });
            btn_row.append (copy_btn);
            if (offer_rebuild_index) {
                var rebuild_btn = new Gtk.Button.with_label (_("Rebuild Index…"));
                rebuild_btn.set_name ("op_feedback_rebuild_index_btn");
                rebuild_btn.add_css_class ("destructive-action");
                var parent_ref = new WeakWindowRef (parent);
                rebuild_btn.clicked.connect (() => {
                    dismiss_dialog (dlg_ref, self_ref);
                    var p = parent_ref.get_window ();
                    var o = ops_ref.get_obj () as RepositoryOperations;
                    if (o != null) {
                        ErrorPresenter.confirm_rebuild_index.begin (p, o);
                    }
                });
                btn_row.append (rebuild_btn);
            }
            var close_btn = new Gtk.Button.with_label (_("Close"));
            close_btn.add_css_class ("suggested-action");
            close_btn.clicked.connect (() => {
                dismiss_dialog (dlg_ref, self_ref);
            });
            btn_row.append (close_btn);
            root.append (btn_row);

            dlg.set_child (root);
            dlg.set_default_widget (close_btn);
            Escape.close_on_escape (dlg);
            if (self_ref != null) {
                dlg.close_request.connect (() => {
                    var fb = self_ref.get_obj () as OperationFeedback;
                    var w = dlg_ref.get_window ();
                    var cur = (fb != null && fb.active_dialog_ref != null) ? fb.active_dialog_ref.get_window () : null;
                    if (fb != null && cur != null && cur == w) {
                        fb.active_dialog_ref = null;
                    }
                    return false;
                });
                ((Gtk.Widget) dlg).destroy.connect (() => {
                    var fb = self_ref.get_obj () as OperationFeedback;
                    var w = dlg_ref.get_window ();
                    var cur = (fb != null && fb.active_dialog_ref != null) ? fb.active_dialog_ref.get_window () : null;
                    if (fb != null && cur != null && cur == w) {
                        fb.active_dialog_ref = null;
                    }
                });
            }
            dlg.present ();
            return dlg;
        }
    }

    /**
     * Inserts a hidden progress bar + Cancel button after `anchor` in a status bar box and
     * shows them whenever `status_vm.network_job` is active.
     */
    public class NetworkStatusBar : GLib.Object {
        public static void attach_after (Gtk.Widget? anchor, NoGit.ViewModels.RepositoryStatusViewModel vm) {
            var bar = (anchor != null) ? (anchor.get_parent () as Gtk.Box) : null;
            if (bar == null) {
                return;
            }
            var progress = new Gtk.ProgressBar ();
            progress.set_valign (Gtk.Align.CENTER);
            progress.set_size_request (120, -1);
            progress.set_visible (false);

            var cancel_btn = new Gtk.Button.with_label (_("Cancel"));
            cancel_btn.set_name ("status_cancel_btn");
            cancel_btn.add_css_class ("sg-compact-btn");
            cancel_btn.set_visible (false);

            var msg_btn = new Gtk.MenuButton ();
            msg_btn.add_css_class ("sg-compact-btn");
            msg_btn.set_label (_("Messages from remote"));
            msg_btn.set_visible (false);
            var pop = new Gtk.Popover ();
            var pop_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            pop_box.set_margin_top (10);
            pop_box.set_margin_bottom (10);
            pop_box.set_margin_start (12);
            pop_box.set_margin_end (12);
            var pop_lbl = new Gtk.Label ("");
            pop_lbl.set_xalign (0);
            pop_lbl.set_wrap (true);
            pop_lbl.set_selectable (true);
            pop_lbl.set_max_width_chars (65);
            pop_box.append (pop_lbl);
            var dismiss_btn = new Gtk.Button.with_label (_("Dismiss"));
            dismiss_btn.set_halign (Gtk.Align.END);
            dismiss_btn.add_css_class ("sg-compact-btn");
            pop_box.append (dismiss_btn);
            pop.set_child (pop_box);
            msg_btn.set_popover (pop);

            bar.insert_child_after (progress, anchor);
            bar.insert_child_after (cancel_btn, progress);
            bar.insert_child_after (msg_btn, cancel_btn);

            var prog_ref = new WeakObjectRef (progress);
            var btn_ref = new WeakObjectRef (cancel_btn);
            var msg_btn_ref = new WeakObjectRef (msg_btn);
            var pop_lbl_ref = new WeakObjectRef (pop_lbl);
            var pop_ref = new WeakObjectRef (pop);
            var vm_ref = new WeakObjectRef (vm);

            cancel_btn.clicked.connect (() => {
                var target = vm_ref.get_obj () as NoGit.ViewModels.RepositoryStatusViewModel;
                var b = btn_ref.get_obj () as Gtk.Button;
                if (target == null) {
                    return;
                }
                if (target.network_job != null) {
                    target.cancel_network_job ();
                } else if (target.write_job_cancellable && b != null) {
                    var win = b.get_root () as Gtk.Window;
                    if (win != null) {
                        confirm_and_abort_write_job.begin (win, target);
                    }
                }
            });
            dismiss_btn.clicked.connect (() => {
                var p = pop_ref.get_obj () as Gtk.Popover;
                if (p != null) {
                    p.popdown ();
                }
                var target = vm_ref.get_obj () as NoGit.ViewModels.RepositoryStatusViewModel;
                if (target != null) {
                    target.clear_server_messages ();
                }
            });

            var tracker = new ProgressTracker (prog_ref, btn_ref, vm_ref);
            progress.set_data<ProgressTracker> ("nogit-net-tracker", tracker);
            ulong vm_sig = vm.notify["network-job"].connect (() => {
                tracker.rebind ();
            });
            ulong wc_sig = vm.notify["write-job-cancellable"].connect (() => {
                tracker.sync ();
            });
            ulong wf_sig = vm.notify["write-progress-fraction"].connect (() => {
                tracker.sync ();
            });
            ulong wp_sig = vm.notify["write-progress-text"].connect (() => {
                tracker.sync ();
            });
            ulong msg_sig = vm.notify["server-messages-text"].connect (() => {
                sync_server_messages (
                    msg_btn_ref.get_obj () as Gtk.MenuButton,
                    pop_lbl_ref.get_obj () as Gtk.Label,
                    vm_ref.get_obj () as NoGit.ViewModels.RepositoryStatusViewModel
                );
            });
            ((Gtk.Widget) progress).destroy.connect (() => {
                var target = vm_ref.get_obj () as NoGit.ViewModels.RepositoryStatusViewModel;
                if (target != null) {
                    if (vm_sig != 0) {
                        target.disconnect (vm_sig);
                        vm_sig = 0;
                    }
                    if (wc_sig != 0) {
                        target.disconnect (wc_sig);
                        wc_sig = 0;
                    }
                    if (wf_sig != 0) {
                        target.disconnect (wf_sig);
                        wf_sig = 0;
                    }
                    if (wp_sig != 0) {
                        target.disconnect (wp_sig);
                        wp_sig = 0;
                    }
                    if (msg_sig != 0) {
                        target.disconnect (msg_sig);
                        msg_sig = 0;
                    }
                }
                tracker.unbind ();
            });
            tracker.rebind ();
            sync_server_messages (msg_btn, pop_lbl, vm);
        }

        private static void sync_server_messages (
            Gtk.MenuButton? btn,
            Gtk.Label? lbl,
            NoGit.ViewModels.RepositoryStatusViewModel? vm
        ) {
            if (btn == null || lbl == null || vm == null) {
                return;
            }
            string? txt = vm.server_messages_text;
            bool show = (txt != null && txt != "");
            btn.set_visible (show);
            if (show) {
                btn.set_label (vm.server_messages_title != "" ? vm.server_messages_title : _("Messages from remote"));
                lbl.set_label (txt);
            } else {
                lbl.set_label ("");
            }
        }

        private static async void confirm_and_abort_write_job (
            Gtk.Window win,
            NoGit.ViewModels.RepositoryStatusViewModel vm
        ) {
            var win_ref = new WeakWindowRef (win);
            var vm_ref = new WeakObjectRef (vm);
            string noun = vm.active_write_cancel_noun ?? _("operation");
            bool abort = yield Confirm.ask (
                win,
                /* TRANSLATORS: %s is the active operation noun (e.g. "fetch", "push"). */
                _("Abort the %s?").printf (noun),
                /* TRANSLATORS: %s is the active operation noun. */
                _("Stop the in-progress %s and restore the previous repository state?").printf (noun),
                _("Abort"),
                _("Keep Running")
            );
            if (!abort) {
                return;
            }
            var target = vm_ref.get_obj () as NoGit.ViewModels.RepositoryStatusViewModel;
            if (target == null) {
                return;
            }
            yield target.cancel_active_write_job_and_wait ();
            if (!target.session.closed && target.session.state != RepoState.CLEAN && target.session.operations != null) {
                yield target.session.operations.abort_operation ();
            }
            var w = win_ref.get_window ();
            if (w != null && !target.session.closed) {
                // keep win_ref alive cleanly until async completes
            }
        }

        private class ProgressTracker : GLib.Object {
            private WeakObjectRef prog_ref;
            private WeakObjectRef btn_ref;
            private WeakObjectRef vm_ref;
            private WeakObjectRef? job_ref = null;
            private ulong frac_sig = 0;
            private ulong cancel_sig = 0;

            public ProgressTracker (WeakObjectRef prog_ref, WeakObjectRef btn_ref, WeakObjectRef vm_ref) {
                this.prog_ref = prog_ref;
                this.btn_ref = btn_ref;
                this.vm_ref = vm_ref;
            }

            public void unbind () {
                if (job_ref != null) {
                    var old = job_ref.get_obj () as NoGit.ViewModels.NetworkJobStatus;
                    if (old != null) {
                        if (frac_sig != 0) old.disconnect (frac_sig);
                        if (cancel_sig != 0) old.disconnect (cancel_sig);
                    }
                    job_ref = null;
                }
                frac_sig = 0;
                cancel_sig = 0;
            }

            public void rebind () {
                unbind ();
                var vm = vm_ref.get_obj () as NoGit.ViewModels.RepositoryStatusViewModel;
                var job = (vm != null) ? vm.network_job : null;
                if (job != null) {
                    job_ref = new WeakObjectRef (job);
                    frac_sig = job.notify["fraction"].connect (() => { sync (); });
                    cancel_sig = job.notify["can-cancel"].connect (() => { sync (); });
                }
                sync ();
            }

            public void sync () {
                var p = prog_ref.get_obj () as Gtk.ProgressBar;
                var b = btn_ref.get_obj () as Gtk.Button;
                var vm = vm_ref.get_obj () as NoGit.ViewModels.RepositoryStatusViewModel;
                if (p == null || b == null) {
                    return;
                }
                var job = (vm != null) ? vm.network_job : null;
                if (job != null) {
                    p.set_visible (true);
                    b.set_visible (true);
                    b.set_sensitive (job.can_cancel);
                    if (job.fraction >= 0.0) {
                        p.set_fraction (job.fraction.clamp (0.0, 1.0));
                    } else {
                        p.pulse ();
                    }
                    return;
                }
                if (vm != null && vm.write_job_cancellable) {
                    p.set_visible (true);
                    b.set_visible (true);
                    b.set_sensitive (true);
                    if (vm.write_progress_fraction >= 0.0) {
                        p.set_fraction (vm.write_progress_fraction.clamp (0.0, 1.0));
                    } else {
                        p.pulse ();
                    }
                    return;
                }
                p.set_visible (false);
                b.set_visible (false);
            }
        }
    }
}
