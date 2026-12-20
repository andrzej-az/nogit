using NoGit.ViewModels;

namespace NoGit.UI {

    public delegate void EditStartDone (bool ok);
    public delegate void ToggleEditStart (GLib.Object vm, owned EditStartDone done);
    public delegate void ToggleEditStop (GLib.Object vm);

    /**
     * Shared plain-text editor pane, Edit toggle, dirty close prompt, word-wrap, and selection
     * helpers used by both IndexEditorView and CompareEditorView. All closures hold weak refs.
     */
    public class EditorHelpers : GLib.Object {

        private static string read_buffer_text (Gtk.TextBuffer buf) {
            Gtk.TextIter s, e;
            buf.get_bounds (out s, out e);
            return buf.get_text (s, e, false);
        }

        private static void set_buffer_clean_text (Gtk.TextBuffer buf, string text, bool clear_undo) {
            buf.set_data<bool> ("nogit-ed-sync", true);
            if (clear_undo) {
                buf.set_enable_undo (false);
            }
            if (read_buffer_text (buf) != text) {
                buf.set_text (text, -1);
            }
            if (clear_undo) {
                buf.set_enable_undo (true);
            }
            buf.set_modified (false);
            buf.set_data<bool> ("nogit-ed-sync", false);
        }

        public static void bind_editable_pane (
            Gtk.TextView tv,
            GLib.Object vm,
            string editing_prop = "editing",
            string text_prop = "editable-text"
        ) {
            tv.set_editable (false);
            var tv_ref = new WeakObjectRef (tv);
            var vm_ref = new WeakObjectRef (vm);
            var buf = tv.get_buffer ();
            var buf_ref = new WeakObjectRef (buf);

            // Only `has_model` may be used inside the closures below: they share one captured
            // block, and capturing `model` (the view model itself) there would let the view
            // model's own signal handlers keep it alive.
            var model = vm as EditableBufferModel;
            bool has_model = model != null;
            if (model != null) {
                model.set_buffer_text_provider (() => {
                    var b = buf_ref.get_obj () as Gtk.TextBuffer;
                    return b != null ? read_buffer_text (b) : null;
                });

                model.buffer_loaded.connect ((text) => {
                    var t = tv_ref.get_obj () as Gtk.TextView;
                    if (t == null) {
                        return;
                    }
                    t.set_editable (true);
                    set_buffer_clean_text (t.get_buffer (), text, true);
                    DiffPanes.validate_text_view (t);
                });

                model.buffer_saved.connect ((text) => {
                    var t = tv_ref.get_obj () as Gtk.TextView;
                    if (t == null) {
                        return;
                    }
                    var b = t.get_buffer ();
                    b.begin_irreversible_action ();
                    b.end_irreversible_action ();
                    set_buffer_clean_text (b, text, true);
                    DiffPanes.validate_text_view (t);
                });

                // O(1) dirty tracking via Gtk.TextBuffer.modified; full text is read only on save.
                buf.modified_changed.connect ((b) => {
                    if (b.get_data<bool> ("nogit-ed-sync")) {
                        return;
                    }
                    var m = vm_ref.get_obj () as EditableBufferModel;
                    if (m != null) {
                        m.set_buffer_dirty (b.get_modified ());
                    }
                });
            }

            vm.notify[editing_prop].connect ((src, _pspec) => {
                var t = tv_ref.get_obj () as Gtk.TextView;
                if (t == null) {
                    return;
                }
                bool ed = false;
                src.get (editing_prop, out ed);
                t.set_editable (ed);
                if (!ed) {
                    var b = t.get_buffer ();
                    b.set_data<bool> ("nogit-ed-sync", true);
                    b.set_modified (false);
                    b.set_data<bool> ("nogit-ed-sync", false);
                } else if (!has_model) {
                    string? txt = null;
                    src.get (text_prop, out txt);
                    set_buffer_clean_text (t.get_buffer (), txt ?? "", true);
                }
                DiffPanes.validate_text_view (t);
            });

            if (model == null) {
                buf.changed.connect ((b) => {
                    if (b.get_data<bool> ("nogit-ed-sync")) {
                        return;
                    }
                    var target = vm_ref.get_obj ();
                    if (target == null) {
                        return;
                    }
                    bool ed = false;
                    target.get (editing_prop, out ed);
                    if (!ed) {
                        return;
                    }
                    string cur = read_buffer_text (b);
                    b.set_data<bool> ("nogit-ed-sync", true);
                    target.set (text_prop, cur);
                    b.set_data<bool> ("nogit-ed-sync", false);
                });
            }
        }

        private static void sync_toggle_state (Gtk.ToggleButton tb, bool active) {
            if (tb.get_active () != active) {
                tb.set_data<bool> ("nogit-toggle-sync", true);
                tb.set_active (active);
                tb.set_data<bool> ("nogit-toggle-sync", false);
            }
        }

        private class EditStartBox : GLib.Object {
            public ToggleEditStart on_start;
            public EditStartBox (owned ToggleEditStart on_start) {
                this.on_start = (owned) on_start;
            }
        }

        private class EditStopBox : GLib.Object {
            public ToggleEditStop on_stop;
            public EditStopBox (owned ToggleEditStop on_stop) {
                this.on_stop = (owned) on_stop;
            }
        }

        public static void bind_edit_toggle (
            Gtk.ToggleButton toggle,
            Gtk.Window window,
            GLib.Object vm,
            string can_edit_prop,
            string editing_prop,
            owned ToggleEditStart on_start,
            owned ToggleEditStop on_stop
        ) {
            vm.bind_property (can_edit_prop, toggle, "sensitive", GLib.BindingFlags.SYNC_CREATE);

            var toggle_ref = new WeakObjectRef (toggle);
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            var start_box = new EditStartBox ((owned) on_start);
            var stop_box = new EditStopBox ((owned) on_stop);

            vm.notify[editing_prop].connect ((src, _pspec) => {
                var tb = toggle_ref.get_obj () as Gtk.ToggleButton;
                if (tb == null || tb.get_data<bool> ("nogit-toggle-pending")) {
                    return;
                }
                bool ed = false;
                src.get (editing_prop, out ed);
                sync_toggle_state (tb, ed);
            });

            toggle.toggled.connect ((tb) => {
                if (tb.get_data<bool> ("nogit-toggle-sync")) {
                    return;
                }
                var v = vm_ref.get_obj ();
                if (v == null) {
                    return;
                }
                bool cur = false;
                v.get (editing_prop, out cur);
                if (tb.get_data<bool> ("nogit-toggle-pending")) {
                    sync_toggle_state (tb, cur);
                    return;
                }
                bool want = tb.get_active ();
                if (want == cur) {
                    return;
                }
                if (want) {
                    run_start_edit (tb, v, editing_prop, start_box);
                } else {
                    var dc = v as DirtyClosable;
                    var w = win_ref.get_window ();
                    if (dc != null && dc.is_dirty () && w != null) {
                        confirm_leave_edit.begin (w, tb, v, dc, stop_box);
                    } else {
                        stop_box.on_stop (v);
                    }
                }
            });
        }

        private static void run_start_edit (
            Gtk.ToggleButton tb,
            GLib.Object vm,
            string editing_prop,
            EditStartBox start_box
        ) {
            var tb_ref = new WeakObjectRef (tb);
            var vm_ref = new WeakObjectRef (vm);
            string prop = editing_prop;
            tb.set_data<bool> ("nogit-toggle-pending", true);
            start_box.on_start (vm, (ok) => {
                var btn = tb_ref.get_obj () as Gtk.ToggleButton;
                var target = vm_ref.get_obj ();
                if (btn == null) {
                    return;
                }
                btn.set_data<bool> ("nogit-toggle-pending", false);
                bool cur = false;
                if (target != null) {
                    target.get (prop, out cur);
                }
                sync_toggle_state (btn, ok && cur);
            });
        }

        private static async void confirm_leave_edit (
            Gtk.Window win,
            Gtk.ToggleButton tb,
            GLib.Object vm,
            DirtyClosable dc,
            EditStopBox stop_box
        ) {
            bool ok = yield Confirm.ask (
                win,
                _("Discard Unsaved Changes?"),
                _("Discard unsaved changes to %s?").printf (dc.dirty_target_name ()),
                _("Discard"),
                _("Keep Editing")
            );
            if (ok) {
                stop_box.on_stop (vm);
            } else {
                sync_toggle_state (tb, true);
            }
        }

        public static void bind_dirty_close (Gtk.Window window, DirtyClosable vm) {
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            window.close_request.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as DirtyClosable;
                if (w == null || v == null || !v.is_dirty ()) {
                    return false;
                }
                confirm_close_dirty.begin (w, v);
                return true;
            });
        }

        private static async void confirm_close_dirty (Gtk.Window win, DirtyClosable vm) {
            bool ok = yield Confirm.ask (
                win,
                _("Unsaved Changes"),
                _("Discard unsaved changes to %s before closing?").printf (vm.dirty_target_name ()),
                _("Discard"),
                _("Cancel")
            );
            if (ok) {
                vm.discard_edits ();
                if (win.get_visible ()) {
                    win.close ();
                } else {
                    win.destroy ();
                }
            }
        }

        public static void bind_word_wrap (
            Gtk.ToggleButton? btn,
            GLib.SimpleActionGroup? actions,
            Gtk.TextView[] views
        ) {
            var view_refs = new Gee.ArrayList<WeakObjectRef> ();
            foreach (var tv in views) {
                view_refs.add (new WeakObjectRef (tv));
            }
            if (btn != null) {
                btn.toggled.connect ((tb) => {
                    Gtk.WrapMode mode = tb.get_active () ? Gtk.WrapMode.WORD_CHAR : Gtk.WrapMode.NONE;
                    foreach (var r in view_refs) {
                        var t = r.get_obj () as Gtk.TextView;
                        if (t != null) {
                            t.set_wrap_mode (mode);
                        }
                    }
                });
            }
            if (actions == null || btn == null) {
                return;
            }
            // One `word_wrap` action per action group toggles every wrap button bound to it, so in
            // the Standard window (History and Local Files each have a Changes panel) the shortcut
            // works on the visible page too, and both pages stay in step.
            var existing = actions.lookup_action ("word_wrap");
            if (existing != null) {
                var known = existing.get_data<Gee.ArrayList<WeakObjectRef>> (WRAP_BUTTONS_KEY);
                if (known != null) {
                    known.add (new WeakObjectRef (btn));
                }
                return;
            }
            var buttons = new Gee.ArrayList<WeakObjectRef> ();
            buttons.add (new WeakObjectRef (btn));
            var act = new GLib.SimpleAction ("word_wrap", null);
            act.set_data<Gee.ArrayList<WeakObjectRef>> (WRAP_BUTTONS_KEY, buttons);
            act.activate.connect (() => {
                Gtk.ToggleButton? first = null;
                foreach (var r in buttons) {
                    first = r.get_obj () as Gtk.ToggleButton;
                    if (first != null) {
                        break;
                    }
                }
                if (first == null) {
                    return;
                }
                bool target = !first.get_active ();
                foreach (var r in buttons) {
                    var b = r.get_obj () as Gtk.ToggleButton;
                    if (b != null) {
                        b.set_active (target);
                    }
                }
            });
            actions.add_action (act);
        }

        private const string WRAP_BUTTONS_KEY = "nogit-word-wrap-buttons";

        public static bool selected_rows_in (Gtk.TextView? tv, out int first_row, out int last_row) {
            first_row = -1;
            last_row = -1;
            if (tv == null) {
                return false;
            }
            var buf = tv.get_buffer ();
            Gtk.TextIter s, e;
            if (!buf.get_selection_bounds (out s, out e) || s.compare (e) == 0) {
                return false;
            }
            if (e.starts_line () && e.get_line () > s.get_line ()) {
                e.backward_line ();
            }
            first_row = s.get_line ();
            last_row = e.get_line ();
            return true;
        }
    }
}
