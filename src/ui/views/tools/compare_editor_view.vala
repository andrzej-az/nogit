using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Compare Editor: two-pane diff with ribbons, overview stripes, find bar, and working-tree
     * editing with safe mtime/etag save checks via {@link NoGit.Services.WorktreeWriter}.
     */
    public class CompareEditorView : View {
        public CompareViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new CompareViewModel (context.session, context.services.settings, context.target);
            bind (builder, window, view_model, view_actions);
            configure_compare_editor (builder);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind (
            Gtk.Builder builder,
            Gtk.Window window,
            CompareViewModel vm,
            GLib.SimpleActionGroup view_actions
        ) {
            var changes = vm.changes;
            var left = builder.get_object ("compare_left_view") as Gtk.TextView;
            var right = builder.get_object ("compare_right_view") as Gtk.TextView;
            DiffPanes? dp = null;
            if (left != null && right != null) {
                dp = DiffPanes.attach (left, right, builder.get_object ("compare_ribbon_center") as Gtk.DrawingArea, changes);
                vm.bind_property ("editing", dp, "right-editing", GLib.BindingFlags.SYNC_CREATE);
                DiffPanes.bind_rollback_only (window, left, right, changes);
                var stripe_l = builder.get_object ("compare_stripe_left") as Gtk.DrawingArea;
                var stripe_r = builder.get_object ("compare_stripe_right") as Gtk.DrawingArea;
                if (stripe_l != null) {
                    DiffPanes.attach_overview (stripe_l, left, changes);
                }
                if (stripe_r != null) {
                    DiffPanes.attach_overview (stripe_r, right, changes);
                }
            }
            var unified_btn = builder.get_object ("compare_mode_unified") as Gtk.ToggleButton;
            var side_btn = builder.get_object ("compare_mode_side") as Gtk.ToggleButton;
            var compact_btn = builder.get_object ("compare_compact_btn") as Gtk.ToggleButton;
            var ignore_ws_btn = builder.get_object ("compare_ignore_ws_btn") as Gtk.ToggleButton;
            var prev_btn = builder.get_object ("compare_prev_change_btn") as Gtk.Button;
            var next_btn = builder.get_object ("compare_next_change_btn") as Gtk.Button;
            if (compact_btn != null) {
                changes.bind_property ("compact", compact_btn, "active",
                                       GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            DiffPanes.bind_toolbar (changes, null,
                                    unified_btn,
                                    side_btn,
                                    ignore_ws_btn,
                                    null,
                                    null);
            // Previous / next change also work while editing: they then move through the
            // changes between the left side and the edited text.
            var dp_ref = new WeakObjectRef (dp);
            var vm_nav_ref = new WeakObjectRef (vm);
            if (prev_btn != null) {
                prev_btn.clicked.connect (() => jump_change (vm_nav_ref, dp_ref, false));
            }
            if (next_btn != null) {
                next_btn.clicked.connect (() => jump_change (vm_nav_ref, dp_ref, true));
            }

            EditorHelpers.bind_dirty_close (window, vm);
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            vm.save_failed.connect ((title, msg) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    Confirm.inform.begin (w, title, msg);
                }
            });

            if (right != null) {
                EditorHelpers.bind_editable_pane (right, vm, "editing", "editable-text");
            }
            // No Edit switch: Side by Side edits the working-tree file, Unified and Compact show
            // the read-only diff. Leaving the editor with unsaved edits asks first.
            vm.leave_edit_requested.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as CompareViewModel;
                if (w != null && v != null) {
                    ask_leave_edit.begin (w, v);
                }
            });

            vm.bind_property ("window-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
            bind_text (builder, "compare_title_label", vm, "window-title");
            bind_text (builder, "compare_left_title_label", vm, "left-title");
            bind_text (builder, "compare_right_title_label", vm, "right-title");
            bind_text (builder, "compare_left_path_label", vm, "path-text");
            bind_text (builder, "compare_right_path_label", vm, "path-text");
            bind_text (builder, "compare_stats_label", changes, "stats-text");
            bind_text (builder, "compare_status_changes_label", vm, "summary-text");
            bind_text (builder, "compare_status_right_label", vm, "status-text");
            set_text (builder, "compare_left_note_label", _("Read-Only"));
            bind_text (builder, "compare_right_note_label", vm, "right-note");
            hide (builder, "compare_status_pos_label");

            var save_btn = builder.get_object ("compare_save_btn") as Gtk.Button;
            if (save_btn != null) {
                vm.bind_property ("can-save", save_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                save_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as CompareViewModel;
                    if (v != null) {
                        v.save.begin ();
                    }
                });
            }

            if (left != null && right != null) {
                EditorHelpers.bind_word_wrap (
                    builder.get_object ("compare_wrap_btn") as Gtk.ToggleButton,
                    view_actions,
                    { left, right }
                );
            }
            install_view_actions (view_actions, vm_ref, vm, changes, ignore_ws_btn, new WeakObjectRef (dp));

            foreach (unowned string id in new string[] { "compare_replace_btn", "compare_replace_all_btn", "compare_replace_entry" }) {
                var w = builder.get_object (id) as Gtk.Widget;
                if (w != null) {
                    w.set_sensitive (false);
                }
            }
        }

        private static void install_view_actions (
            GLib.SimpleActionGroup actions,
            WeakObjectRef vm_ref,
            CompareViewModel vm,
            ChangesPanelViewModel changes,
            Gtk.ToggleButton? ignore_ws_btn,
            WeakObjectRef dp_ref
        ) {
            if (actions.lookup_action ("save") == null) {
                var act = new GLib.SimpleAction ("save", null);
                vm.bind_property ("can-save", act, "enabled", GLib.BindingFlags.SYNC_CREATE);
                act.activate.connect (() => {
                    var v = vm_ref.get_obj () as CompareViewModel;
                    if (v != null) v.save.begin ();
                });
                actions.add_action (act);
            }
            if (actions.lookup_action ("reload") == null) {
                var act = new GLib.SimpleAction ("reload", null);
                vm.bind_property ("dirty", act, "enabled", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.INVERT_BOOLEAN);
                act.activate.connect (() => {
                    var v = vm_ref.get_obj () as CompareViewModel;
                    if (v != null) v.reload ();
                });
                actions.add_action (act);
            }
            var ch_ref = new WeakObjectRef (changes);
            if (actions.lookup_action ("view_unified") == null) {
                var act = new GLib.SimpleAction ("view_unified", null);
                act.activate.connect (() => {
                    var ch = ch_ref.get_obj () as ChangesPanelViewModel;
                    if (ch != null) ch.unified = true;
                });
                actions.add_action (act);
            }
            if (actions.lookup_action ("view_side_by_side") == null) {
                var act = new GLib.SimpleAction ("view_side_by_side", null);
                act.activate.connect (() => {
                    var ch = ch_ref.get_obj () as ChangesPanelViewModel;
                    if (ch != null) ch.unified = false;
                });
                actions.add_action (act);
            }
            if (actions.lookup_action ("ignore_ws") == null && ignore_ws_btn != null) {
                var btn_ref = new WeakObjectRef (ignore_ws_btn);
                var act = new GLib.SimpleAction ("ignore_ws", null);
                act.activate.connect (() => {
                    var b = btn_ref.get_obj () as Gtk.ToggleButton;
                    if (b != null) b.set_active (!b.get_active ());
                });
                actions.add_action (act);
            }
            if (actions.lookup_action ("prev_change") == null) {
                var act = new GLib.SimpleAction ("prev_change", null);
                act.activate.connect (() => jump_change (vm_ref, dp_ref, false));
                actions.add_action (act);
            }
            if (actions.lookup_action ("next_change") == null) {
                var act = new GLib.SimpleAction ("next_change", null);
                act.activate.connect (() => jump_change (vm_ref, dp_ref, true));
                actions.add_action (act);
            }
        }

        private static async void ask_leave_edit (Gtk.Window win, CompareViewModel vm) {
            int choice = yield Confirm.choose (
                win,
                _("Save Changes?"),
                _("%s has unsaved edits. This view is read-only: save them before switching?").printf (
                    vm.dirty_target_name ()),
                { _("Cancel"), _("Discard"), _("Save") },
                2, 0
            );
            yield vm.finish_leave_edit (choice);
        }

        /* Next / previous change: through the loaded diff, or while editing through the edited text. */
        private static void jump_change (WeakObjectRef vm_ref, WeakObjectRef dp_ref, bool forward) {
            var v = vm_ref.get_obj () as CompareViewModel;
            if (v == null) {
                return;
            }
            if (v.editing) {
                var d = dp_ref.get_obj () as DiffPanes;
                if (d != null) {
                    d.jump_edit_change (forward);
                }
            } else if (forward) {
                v.changes.next_change ();
            } else {
                v.changes.prev_change ();
            }
        }

        internal static void bind_text (Gtk.Builder builder, string id, GLib.Object source, string property) {
            var label = builder.get_object (id) as Gtk.Label;
            if (label != null) {
                source.bind_property (property, label, "label", GLib.BindingFlags.SYNC_CREATE);
            }
        }

        internal static void set_text (Gtk.Builder builder, string id, string text) {
            var label = builder.get_object (id) as Gtk.Label;
            if (label != null) {
                label.set_label (text);
            }
        }

        internal static void hide (Gtk.Builder builder, string id) {
            var w = builder.get_object (id) as Gtk.Widget;
            if (w != null) {
                w.set_visible (false);
            }
        }

        internal static void configure_compare_editor (Gtk.Builder builder) {
            var find_toggle = builder.get_object ("compare_find_toggle") as Gtk.ToggleButton;
            var find_bar = builder.get_object ("compare_find_bar") as Gtk.Widget;
            if (find_toggle != null && find_bar != null) {
                var toggle_ref = new WeakObjectRef (find_toggle);
                var bar_ref = new WeakObjectRef (find_bar);
                find_toggle.toggled.connect (() => {
                    var t = toggle_ref.get_obj () as Gtk.ToggleButton;
                    var b = bar_ref.get_obj () as Gtk.Widget;
                    if (t != null && b != null) {
                        b.set_visible (t.get_active ());
                    }
                });
            }
        }
    }
}
