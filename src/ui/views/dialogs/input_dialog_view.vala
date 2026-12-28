using NoGit.ViewModels;

namespace NoGit.UI {

    public delegate bool InputDialogTestHandler (InputDialogViewModel vm);

    public delegate void InputAcceptCallback ();

    internal class InputDialogHandlerBox : GLib.Object {
        public InputDialogTestHandler handler;

        public InputDialogHandlerBox (owned InputDialogTestHandler handler) {
            this.handler = (owned) handler;
        }
    }

    /**
     * Shared input dialog (`dialog_input` in `dialogs_workflow.ui`) backed by
     * {@link InputDialogViewModel}. Supports both standalone preview and modal {@link ask}.
     */
    public class InputDialogView : View {
        private static InputDialogHandlerBox? test_handler = null;

        public InputDialogViewModel? view_model { get; private set; }

        /** Test hook allowing automated UI tests to inspect and answer prompts synchronously. */
        public static void set_test_handler (owned InputDialogTestHandler? handler) {
            test_handler = (handler == null) ? null : new InputDialogHandlerBox ((owned) handler);
        }

        /** Presents `dialog_input` modally for `vm`; returns true if the user accepted. */
        public static async bool ask (Gtk.Window? parent, InputDialogViewModel vm) {
            if (test_handler != null) {
                return test_handler.handler (vm);
            }
            var waiter = new ModalInputWaiter (parent, vm);
            return yield waiter.run ();
        }

        protected override void configure () {
            view_model = new InputDialogViewModel (
                _("Add Tag"),
                _("Tag:"),
                "",
                _("Add Tag")
            ) {
                banner_subtitle = _("Create a tag or save local changes using the shared input dialog."),
                entry_placeholder = "v1.0.0",
                show_message = true,
                message_label = _("Message (optional):"),
                show_check1 = true,
                check1_label = _("Include untracked files"),
                show_check2 = true,
                check2_label = _("Keep staged changes")
            };
            configure_input_dialog (builder, window, view_model, () => {
                // Preview screen: closing mirrors OK when valid.
            });
            ViewHelpers.wire_close_button (builder, "input_dialog_ok_btn", window);
            ViewHelpers.wire_close_button (builder, "input_dialog_cancel_btn", window);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        internal static void configure_input_dialog (
            Gtk.Builder builder,
            Gtk.Window window,
            InputDialogViewModel vm,
            owned InputAcceptCallback? on_accept = null
        ) {
            var header_title = builder.get_object ("input_dialog_header_title") as Gtk.Label;
            var subtitle = builder.get_object ("input_dialog_subtitle") as Gtk.Label;
            var entry_row = builder.get_object ("input_dialog_entry_row") as Gtk.Widget;
            var entry_lbl = builder.get_object ("input_dialog_entry_label") as Gtk.Label;
            var entry = builder.get_object ("input_dialog_entry") as Gtk.Entry;
            var err_lbl = builder.get_object ("input_dialog_error_label") as Gtk.Label;
            var msg_box = builder.get_object ("input_dialog_message_box") as Gtk.Widget;
            var msg_lbl = builder.get_object ("input_dialog_message_label") as Gtk.Label;
            var msg_view = builder.get_object ("input_dialog_message_view") as Gtk.TextView;
            var chk1 = builder.get_object ("input_dialog_check1") as Gtk.CheckButton;
            var chk2 = builder.get_object ("input_dialog_check2") as Gtk.CheckButton;
            var ok_btn = builder.get_object ("input_dialog_ok_btn") as Gtk.Button;
            var alt_ok_btn = builder.get_object ("input_dialog_alt_ok_btn") as Gtk.Button;

            var vm_ref = new WeakObjectRef (vm);

            window.set_title (vm.title);
            if (header_title != null) {
                vm.bind_property ("title", header_title, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (subtitle != null) {
                vm.bind_property ("banner-subtitle", subtitle, "label", GLib.BindingFlags.SYNC_CREATE);
                subtitle.set_visible (vm.banner_subtitle != "");
            }
            if (entry_row != null) {
                vm.bind_property ("show-entry", entry_row, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (entry_lbl != null) {
                vm.bind_property ("entry-label", entry_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (entry != null) {
                if (vm.entry_placeholder != "") {
                    entry.set_placeholder_text (vm.entry_placeholder);
                }
                vm.bind_property (
                    "value", entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
                entry.set_position (-1);
                entry.activate.connect (() => {
                    var v = vm_ref.get_obj () as InputDialogViewModel;
                    if (v != null && v.can_accept && on_accept != null) {
                        v.accepted_alt = false;
                        on_accept ();
                    }
                });
            }
            if (err_lbl != null) {
                vm.bind_property ("error-message", err_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("has-error", err_lbl, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (msg_box != null) {
                vm.bind_property ("show-message", msg_box, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (msg_lbl != null) {
                vm.bind_property ("message-label", msg_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (msg_view != null) {
                var buf = msg_view.get_buffer ();
                if (vm.message != "") {
                    buf.set_text (vm.message, -1);
                }
                var buf_ref = new WeakObjectRef (buf);
                buf.changed.connect (() => {
                    var b = buf_ref.get_obj () as Gtk.TextBuffer;
                    var v = vm_ref.get_obj () as InputDialogViewModel;
                    if (b == null || v == null) {
                        return;
                    }
                    Gtk.TextIter start, end;
                    b.get_bounds (out start, out end);
                    v.message = b.get_text (start, end, false);
                });
            }
            if (chk1 != null) {
                vm.bind_property ("show-check1", chk1, "visible", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("check1-label", chk1, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property (
                    "check1-active", chk1, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (chk2 != null) {
                vm.bind_property ("show-check2", chk2, "visible", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("check2-label", chk2, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property (
                    "check2-active", chk2, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (ok_btn != null) {
                vm.bind_property ("ok-label", ok_btn, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("can-accept", ok_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                ok_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as InputDialogViewModel;
                    if (v != null && v.can_accept && on_accept != null) {
                        v.accepted_alt = false;
                        on_accept ();
                    }
                });
            }
            if (alt_ok_btn != null) {
                vm.bind_property ("show-alt-ok", alt_ok_btn, "visible", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("alt-ok-label", alt_ok_btn, "label", GLib.BindingFlags.SYNC_CREATE);
                if (vm.alt_ok_tooltip != "") {
                    alt_ok_btn.set_tooltip_text (vm.alt_ok_tooltip);
                }
                vm.bind_property ("can-accept", alt_ok_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                alt_ok_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as InputDialogViewModel;
                    if (v != null && v.can_accept && on_accept != null) {
                        v.accepted_alt = true;
                        on_accept ();
                    }
                });
            }
        }

        private class ModalInputWaiter : GLib.Object {
            private Gtk.Window win;
            private bool accepted = false;
            private bool finished = false;
            private GLib.SourceFunc? resume = null;

            public ModalInputWaiter (Gtk.Window? parent, InputDialogViewModel vm) {
                try {
                    var b = View.load_ui_window ("dialogs_workflow.ui", "dialog_input", out win);
                    win.set_modal (true);
                    if (parent != null) {
                        win.set_transient_for (parent);
                    }
                    configure_input_dialog (b, win, vm, () => {
                        accepted = true;
                        complete ();
                    });
                    var cancel_btn = b.get_object ("input_dialog_cancel_btn") as Gtk.Button;
                    if (cancel_btn != null) {
                        cancel_btn.clicked.connect (() => {
                            accepted = false;
                            complete ();
                        });
                    }
                    win.close_request.connect (() => {
                        accepted = false;
                        complete ();
                        return false;
                    });
                    Escape.close_on_escape (win);
                } catch (GLib.Error e) {
                    warning ("Failed to load dialog_input: %s", e.message);
                    win = new Gtk.Window ();
                    finished = true;
                }
            }

            private void complete () {
                if (finished) {
                    return;
                }
                finished = true;
                win.destroy ();
                if (resume != null) {
                    var cb = (owned) resume;
                    resume = null;
                    cb ();
                }
            }

            public async bool run () {
                if (!finished) {
                    win.present ();
                    resume = run.callback;
                    yield;
                }
                return accepted;
            }
        }
    }
}
