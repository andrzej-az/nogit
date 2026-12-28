namespace NoGit.UI {

    public class ConfirmResult : GLib.Object {
        public bool confirmed { get; construct; }
        public bool option_checked { get; construct; }

        public ConfirmResult (bool confirmed, bool option_checked = false) {
            Object (confirmed: confirmed, option_checked: option_checked);
        }
    }

    public delegate bool ConfirmTestHandler (
        string title,
        string body,
        string destructive_label,
        string? option_label,
        ref bool option_checked
    );

    public delegate int ConfirmChooseTestHandler (
        string title,
        string body,
        string[] buttons,
        int default_button,
        int cancel_button
    );

    /** The answer of {@link Confirm.choose_with_option}: the button and the check box. */
    public class ConfirmChoice : GLib.Object {
        public int index { get; construct; }
        public bool option_checked { get; construct; }

        public ConfirmChoice (int index, bool option_checked = false) {
            Object (index: index, option_checked: option_checked);
        }
    }

    public delegate int ConfirmChooseOptionTestHandler (
        string title,
        string body,
        string[] buttons,
        int default_button,
        int cancel_button,
        string? option_label,
        ref bool option_checked
    );

    internal class ConfirmChooseOptionHandlerBox : GLib.Object {
        public ConfirmChooseOptionTestHandler handler;

        public ConfirmChooseOptionHandlerBox (owned ConfirmChooseOptionTestHandler handler) {
            this.handler = (owned) handler;
        }
    }

    internal class ConfirmHandlerBox : GLib.Object {
        public ConfirmTestHandler handler;

        public ConfirmHandlerBox (owned ConfirmTestHandler handler) {
            this.handler = (owned) handler;
        }
    }

    internal class ConfirmChooseHandlerBox : GLib.Object {
        public ConfirmChooseTestHandler handler;

        public ConfirmChooseHandlerBox (owned ConfirmChooseTestHandler handler) {
            this.handler = (owned) handler;
        }
    }

    /**
     * Destructive-action confirmation prompts. Uses {@link Gtk.AlertDialog} for plain
     * confirmations and a compact modal dialog when an extra checkbox option is required.
     */
    /** Escape closes a hand-built dialog window (Gtk.Window does not do that by itself). */
    public class Escape : GLib.Object {
        public static void close_on_escape (Gtk.Window win) {
            var keys = new Gtk.EventControllerKey ();
            var win_ref = new WeakWindowRef (win);
            keys.key_pressed.connect ((keyval, keycode, state) => {
                if (keyval != Gdk.Key.Escape) {
                    return false;
                }
                var w = win_ref.get_window ();
                if (w != null) {
                    w.close ();
                }
                return true;
            });
            ((Gtk.Widget) win).add_controller (keys);
        }
    }

    public class Confirm : GLib.Object {
        private static ConfirmHandlerBox? test_handler = null;
        private static ConfirmChooseHandlerBox? choose_test_handler = null;
        private static ConfirmChooseOptionHandlerBox? choose_option_test_handler = null;

        /** Test hook allowing automated UI tests to inspect and answer prompts synchronously. */
        public static void set_test_handler (owned ConfirmTestHandler? handler) {
            test_handler = (handler == null) ? null : new ConfirmHandlerBox ((owned) handler);
        }

        /** Test hook for multi-button choice dialogs via {@link choose}. */
        public static void set_choose_test_handler (owned ConfirmChooseTestHandler? handler) {
            choose_test_handler = (handler == null) ? null : new ConfirmChooseHandlerBox ((owned) handler);
        }

        /** Test hook for {@link choose_with_option}; without it the choose hook answers (option off). */
        public static void set_choose_option_test_handler (owned ConfirmChooseOptionTestHandler? handler) {
            choose_option_test_handler = (handler == null) ? null : new ConfirmChooseOptionHandlerBox ((owned) handler);
        }

        /**
         * Like {@link choose}, with a check box under the text (none when `option_label` is null).
         * Buttons run left to right; `default_button` is the suggested one and Enter's.
         */
        public static async ConfirmChoice choose_with_option (
            Gtk.Window? parent,
            string title,
            string body,
            string[] buttons,
            int default_button,
            int cancel_button,
            string? option_label
        ) {
            if (choose_option_test_handler != null) {
                bool opt = false;
                int i = choose_option_test_handler.handler (title, body, buttons, default_button, cancel_button, option_label, ref opt);
                return new ConfirmChoice (i, opt);
            }
            if (option_label == null || choose_test_handler != null || test_handler != null) {
                int i = yield choose (parent, title, body, buttons, default_button, cancel_button);
                return new ConfirmChoice (i, false);
            }
            var waiter = new ChoiceDialogWaiter (parent, title, body, buttons, default_button, cancel_button, option_label);
            return yield waiter.run ();
        }

        private class ChoiceDialogWaiter : GLib.Object {
            private Gtk.Window win;
            private Gtk.CheckButton check;
            private int chosen;
            private int cancel_index;
            private bool finished = false;
            private bool result_option = false;
            private GLib.SourceFunc? resume = null;

            public ChoiceDialogWaiter (Gtk.Window? parent, string title, string body, string[] buttons,
                                       int default_button, int cancel_button, string option_label) {
                cancel_index = cancel_button;
                chosen = cancel_button;
                win = new Gtk.Window ();
                win.set_title (title);
                win.set_modal (true);
                win.set_resizable (false);
                win.set_default_size (460, -1);
                win.add_css_class ("sg-dialog");
                if (parent != null) {
                    win.set_transient_for (parent);
                }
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

                var body_lbl = new Gtk.Label (body);
                body_lbl.set_xalign (0);
                body_lbl.set_wrap (true);
                body_lbl.set_max_width_chars (64);
                root.append (body_lbl);

                check = new Gtk.CheckButton.with_label (option_label);
                root.append (check);

                var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                btn_row.set_halign (Gtk.Align.END);
                btn_row.set_margin_top (6);
                for (int i = 0; i < buttons.length; i++) {
                    var b = new Gtk.Button.with_label (buttons[i]);
                    b.set_data<int> ("nogit-choice", i);
                    if (i == default_button) {
                        b.add_css_class ("suggested-action");
                        win.set_default_widget (b);
                    }
                    b.clicked.connect (on_button);
                    btn_row.append (b);
                }
                root.append (btn_row);
                win.close_request.connect (() => {
                    complete (cancel_index);
                    return false;
                });
                win.set_child (root);
                Escape.close_on_escape (win);
            }

            private void on_button (Gtk.Button b) {
                complete (b.get_data<int> ("nogit-choice"));
            }

            private void complete (int index) {
                if (finished) {
                    return;
                }
                finished = true;
                chosen = index;
                result_option = check.get_active ();
                win.destroy ();
                if (resume != null) {
                    var cb = (owned) resume;
                    resume = null;
                    cb ();
                }
            }

            public async ConfirmChoice run () {
                win.present ();
                if (!finished) {
                    resume = run.callback;
                    yield;
                }
                return new ConfirmChoice (chosen, chosen != cancel_index && result_option);
            }
        }

        public static async bool ask (
            Gtk.Window? parent,
            string title,
            string body,
            string? destructive_label = null,
            string? cancel_label = null
        ) {
            string ok_lbl = destructive_label ?? _("Delete");
            string cancel_lbl = cancel_label ?? _("Cancel");
            if (test_handler != null) {
                bool opt = false;
                return test_handler.handler (title, body, ok_lbl, null, ref opt);
            }
            int choice = yield run_alert_choose (parent, title, body, { cancel_lbl, ok_lbl }, 0, 0);
            return choice == 1;
        }

        /** Multi-button confirmation returning the clicked button index or `cancel_button`. */
        public static async int choose (
            Gtk.Window? parent,
            string title,
            string body,
            string[] buttons,
            int default_button = 0,
            int cancel_button = 0
        ) {
            if (choose_test_handler != null) {
                return choose_test_handler.handler (title, body, buttons, default_button, cancel_button);
            }
            if (test_handler != null) {
                bool opt = false;
                string def_lbl = (default_button >= 0 && default_button < buttons.length)
                    ? buttons[default_button] : _("OK");
                return test_handler.handler (title, body, def_lbl, null, ref opt) ? default_button : cancel_button;
            }
            return yield run_alert_choose (parent, title, body, buttons, default_button, cancel_button);
        }

        /** A message with one button (failures that no operation alert covers). */
        public static async void inform (Gtk.Window? parent, string title, string body) {
            string ok_lbl = _("OK");
            if (test_handler != null) {
                bool opt = false;
                test_handler.handler (title, body, ok_lbl, null, ref opt);
                return;
            }
            yield run_alert_choose (parent, title, body, { ok_lbl }, 0, 0);
        }

        private static async int run_alert_choose (
            Gtk.Window? parent,
            string title,
            string body,
            string[] buttons,
            int default_button,
            int cancel_button
        ) {
            var dlg = new Gtk.AlertDialog ("%s", title);
            dlg.set_detail (body);
            dlg.set_buttons (buttons);
            dlg.set_cancel_button (cancel_button);
            dlg.set_default_button (default_button);
            dlg.set_modal (true);
            try {
                return yield dlg.choose (parent, null);
            } catch (GLib.Error e) {
                return cancel_button;
            }
        }

        public static async ConfirmResult ask_with_option (
            Gtk.Window? parent,
            string title,
            string body,
            string option_label,
            bool option_default = false,
            string? destructive_label = null,
            string? cancel_label = null,
            bool destructive = true
        ) {
            string ok_lbl = destructive_label ?? _("Delete");
            string cancel_lbl = cancel_label ?? _("Cancel");
            if (test_handler != null) {
                bool opt = option_default;
                bool ok = test_handler.handler (title, body, ok_lbl, option_label, ref opt);
                return new ConfirmResult (ok, opt);
            }
            var waiter = new OptionDialogWaiter (
                parent, title, body, option_label, option_default, ok_lbl, cancel_lbl, destructive
            );
            return yield waiter.run ();
        }

        private class OptionDialogWaiter : GLib.Object {
            private Gtk.Window win;
            private Gtk.CheckButton check;
            private bool confirmed = false;
            private bool finished = false;
            private GLib.SourceFunc? resume = null;

            public OptionDialogWaiter (
                Gtk.Window? parent,
                string title,
                string body,
                string option_label,
                bool option_default,
                string destructive_label,
                string cancel_label,
                bool destructive
            ) {
                win = new Gtk.Window ();
                win.set_title (title);
                win.set_modal (true);
                win.set_resizable (false);
                win.set_default_size (420, -1);
                win.add_css_class ("sg-dialog");
                if (parent != null) {
                    win.set_transient_for (parent);
                }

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

                var body_lbl = new Gtk.Label (body);
                body_lbl.set_xalign (0);
                body_lbl.set_wrap (true);
                body_lbl.set_max_width_chars (60);
                root.append (body_lbl);

                check = new Gtk.CheckButton.with_label (option_label);
                check.set_active (option_default);
                root.append (check);

                var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                btn_row.set_halign (Gtk.Align.END);
                btn_row.set_margin_top (6);

                var cancel_btn = new Gtk.Button.with_label (cancel_label);
                var ok_btn = new Gtk.Button.with_label (destructive_label);
                ok_btn.add_css_class (destructive ? "destructive-action" : "suggested-action");

                cancel_btn.clicked.connect (() => {
                    confirmed = false;
                    complete ();
                });
                ok_btn.clicked.connect (() => {
                    confirmed = true;
                    complete ();
                });
                win.close_request.connect (() => {
                    confirmed = false;
                    complete ();
                    return false;
                });

                btn_row.append (cancel_btn);
                btn_row.append (ok_btn);
                root.append (btn_row);

                win.set_child (root);
                // A destructive prompt defaults to Cancel; a routine one (push) to its action.
                win.set_default_widget (destructive ? cancel_btn : ok_btn);
                Escape.close_on_escape (win);
            }

            private void complete () {
                if (finished) {
                    return;
                }
                finished = true;
                // Before resuming: the caller continues synchronously inside cb ().
                result_option = check.get_active ();
                win.destroy ();
                if (resume != null) {
                    var cb = (owned) resume;
                    resume = null;
                    cb ();
                }
            }

            private bool result_option = false;

            public async ConfirmResult run () {
                win.present ();
                if (!finished) {
                    resume = run.callback;
                    yield;
                }
                return new ConfirmResult (confirmed, result_option);
            }
        }
    }
}
