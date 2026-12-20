using NoGit.ViewModels;

namespace NoGit.UI {

    /** Binds the unified Changes diff panel fragment for both commit and working-tree sources. */
    internal class ChangesPanel : GLib.Object {

        public static void bind (PanelContext ctx, PanelRef pref) {
            string p = ctx.prefix;
            var title = ctx.builder.get_object ("%s_changes_title_label".printf (p)) as Gtk.Label;
            var state = ctx.builder.get_object ("%s_changes_state_label".printf (p)) as Gtk.Widget;
            var stats = ctx.builder.get_object ("%s_changes_stats_label".printf (p)) as Gtk.Label;
            var kind = ctx.builder.get_object ("%s_changes_kind_label".printf (p)) as Gtk.Widget;
            var stage_btn = ctx.builder.get_object ("%s_hunk_stage_btn".printf (p)) as Gtk.Button;
            var unstage_btn = ctx.builder.get_object ("%s_hunk_unstage_btn".printf (p)) as Gtk.Button;
            var discard_btn = ctx.builder.get_object ("%s_hunk_discard_btn".printf (p)) as Gtk.Button;
            var unified = ctx.builder.get_object ("%s_diff_mode_unified".printf (p)) as Gtk.ToggleButton;
            var side = ctx.builder.get_object ("%s_diff_mode_side".printf (p)) as Gtk.ToggleButton;
            var compact_btn = ctx.builder.get_object ("%s_diff_compact".printf (p)) as Gtk.ToggleButton;
            var word_wrap = ctx.builder.get_object ("%s_diff_word_wrap".printf (p)) as Gtk.ToggleButton;
            var ignore_ws = ctx.builder.get_object ("%s_diff_ignore_ws".printf (p)) as Gtk.ToggleButton;
            var prev_btn = ctx.builder.get_object ("%s_diff_prev_btn".printf (p)) as Gtk.Button;
            var next_btn = ctx.builder.get_object ("%s_diff_next_btn".printf (p)) as Gtk.Button;
            var left = ctx.builder.get_object ("%s_diff_left".printf (p)) as Gtk.TextView;
            var right = ctx.builder.get_object ("%s_diff_right".printf (p)) as Gtk.TextView;
            var ribbon = ctx.builder.get_object ("%s_diff_ribbon".printf (p)) as Gtk.DrawingArea;
            var edit_toggle = ctx.builder.get_object ("%s_diff_edit_toggle".printf (p)) as Gtk.ToggleButton;
            var save_btn = ctx.builder.get_object ("%s_diff_save_btn".printf (p)) as Gtk.Button;

            if (state != null) {
                state.set_visible (false);
            }
            if (kind != null) {
                kind.set_visible (false);
            }
            if (stage_btn != null) {
                stage_btn.set_visible (pref.hunk_buttons);
            }
            if (unstage_btn != null) {
                unstage_btn.set_visible (pref.hunk_buttons);
            }
            if (discard_btn != null) {
                discard_btn.set_visible (pref.hunk_buttons);
            }
            if (prev_btn != null) {
                prev_btn.set_visible (pref.diff_nav);
            }
            if (next_btn != null) {
                next_btn.set_visible (pref.diff_nav);
            }

            ViewHelpers.convert_to_subtoolbar (
                ctx.builder,
                "%s_changes_toolbar".printf (p),
                "%s_changes_title_label".printf (p),
                null,
                false,
                false
            );

            if (ctx.changes_vm == null) {
                if (stats != null) {
                    stats.set_visible (false);
                }
                return;
            }

            if (stats != null) {
                if (pref.diff_nav) {
                    ctx.changes_vm.bind_property ("stats-text", stats, "label", GLib.BindingFlags.SYNC_CREATE);
                    ctx.changes_vm.bind_property (
                        "stats-text",
                        stats,
                        "visible",
                        GLib.BindingFlags.SYNC_CREATE,
                        non_empty_string
                    );
                } else {
                    stats.set_visible (false);
                }
            }

            if (left != null && right != null) {
                DiffPanes.attach (left, right, ribbon, ctx.changes_vm, pref.register_view_actions);
                if (word_wrap != null) {
                    bool default_wrap = (ctx.view_context != null && ctx.view_context.services != null)
                        ? ctx.view_context.services.settings.diff_word_wrap
                        : false;
                    // Always the view's actions: unlike the hunk actions, one `word_wrap` action
                    // serves every Changes panel of the window (see EditorHelpers.bind_word_wrap).
                    EditorHelpers.bind_word_wrap (word_wrap, ctx.view_actions, { left, right });
                    word_wrap.set_active (default_wrap);
                    Gtk.WrapMode init_mode = default_wrap ? Gtk.WrapMode.WORD_CHAR : Gtk.WrapMode.NONE;
                    left.set_wrap_mode (init_mode);
                    right.set_wrap_mode (init_mode);
                }
                if (pref.hunk_buttons && ctx.window != null) {
                    DiffPanes.bind_patch_toolbar (
                        ctx.window,
                        left,
                        ctx.changes_vm,
                        stage_btn,
                        unstage_btn,
                        discard_btn
                    );
                }
                if (pref.hunk_buttons && ctx.window != null && ctx.worktree_edit_vm != null
                    && edit_toggle != null && save_btn != null) {
                    bind_editing (
                        ctx.window, ctx.worktree_edit_vm, left, right, edit_toggle, save_btn,
                        { unified, side, compact_btn, ignore_ws, prev_btn, next_btn }
                    );
                }
            }

            if (compact_btn != null) {
                ctx.changes_vm.bind_property (
                    "compact",
                    compact_btn,
                    "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            DiffPanes.bind_toolbar (
                ctx.changes_vm,
                title,
                unified,
                side,
                ignore_ws,
                pref.diff_nav ? prev_btn : null,
                pref.diff_nav ? next_btn : null
            );
        }

        /**
         * Edit / Save for the working-tree side: the right pane becomes the file itself. Moving to
         * another file with unsaved edits asks to save or discard them, and so does closing the
         * window.
         */
        private static void bind_editing (
            Gtk.Window window,
            WorktreeEditViewModel vm,
            Gtk.TextView left,
            Gtk.TextView right,
            Gtk.ToggleButton edit_toggle,
            Gtk.Button save_btn,
            Gtk.Widget?[] locked_while_editing
        ) {
            edit_toggle.set_visible (true);
            vm.bind_property ("editing", save_btn, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-save", save_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            foreach (var w in locked_while_editing) {
                if (w != null) {
                    vm.bind_property ("editing", w, "sensitive",
                                      GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.INVERT_BOOLEAN);
                }
            }
            var dp = DiffPanes.of (left);
            if (dp != null) {
                vm.bind_property ("editing", dp, "right-editing", GLib.BindingFlags.SYNC_CREATE);
            }
            EditorHelpers.bind_editable_pane (right, vm, "editing", "editable-text");
            EditorHelpers.bind_edit_toggle (
                edit_toggle, window, vm, "can-edit", "editing",
                (v, done) => {
                    var evm = (WorktreeEditViewModel) v;
                    evm.begin_edit.begin ((_o, r) => done (evm.begin_edit.end (r)));
                },
                (v) => { ((WorktreeEditViewModel) v).stop_editing (); }
            );

            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            save_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as WorktreeEditViewModel;
                if (v != null) {
                    v.save.begin ();
                }
            });
            vm.save_failed.connect ((title, msg) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    Confirm.inform.begin (w, title, msg);
                }
            });
            vm.switched_while_dirty.connect ((path) => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as WorktreeEditViewModel;
                if (w != null && v != null) {
                    ask_save_on_switch.begin (w, v, path);
                }
            });

            // Ctrl+S saves, Escape leaves edit mode (asking first when there are unsaved edits).
            var keys = new Gtk.ShortcutController ();
            keys.set_scope (Gtk.ShortcutScope.LOCAL);
            keys.add_shortcut (new Gtk.Shortcut (
                Gtk.ShortcutTrigger.parse_string ("<Control>s"),
                new Gtk.CallbackAction ((_w, _a) => {
                    var v = vm_ref.get_obj () as WorktreeEditViewModel;
                    if (v == null || !v.can_save) {
                        return false;
                    }
                    v.save.begin ();
                    return true;
                })
            ));
            var toggle_ref = new WeakObjectRef (edit_toggle);
            keys.add_shortcut (new Gtk.Shortcut (
                Gtk.ShortcutTrigger.parse_string ("Escape"),
                new Gtk.CallbackAction ((_w, _a) => {
                    var t = toggle_ref.get_obj () as Gtk.ToggleButton;
                    if (t == null || !t.get_active ()) {
                        return false;
                    }
                    t.set_active (false);
                    return true;
                })
            ));
            right.add_controller (keys);

            ulong close_id = window.close_request.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as WorktreeEditViewModel;
                if (w == null || v == null || !v.is_dirty ()) {
                    return false;
                }
                ask_save_on_close.begin (w, v);
                return true;
            });
            WindowAttachments.of (window).track_handler (window, close_id);
        }

        private static async void ask_save_on_switch (Gtk.Window win, WorktreeEditViewModel vm, string path) {
            int choice = yield Confirm.choose (
                win,
                _("Save Changes?"),
                _("%s has unsaved edits. Save them before showing another file?").printf (path),
                { _("Discard"), _("Save") },
                1, 0
            );
            yield vm.finish_switch (choice == 1);
        }

        private static async void ask_save_on_close (Gtk.Window win, WorktreeEditViewModel vm) {
            int choice = yield Confirm.choose (
                win,
                _("Unsaved Changes"),
                _("%s has unsaved edits. Save them before closing?").printf (vm.edit_path),
                { _("Cancel"), _("Discard"), _("Save") },
                2, 0
            );
            if (choice == 0) {
                return;
            }
            if (choice == 2 && !(yield vm.save ())) {
                return;
            }
            vm.stop_editing ();
            if (win.get_visible ()) {
                win.close ();
            } else {
                win.destroy ();
            }
        }

        private static bool non_empty_string (GLib.Binding binding, GLib.Value from, ref GLib.Value to) {
            string? s = from.get_string ();
            to.set_boolean (s != null && s != "");
            return true;
        }
    }
}
