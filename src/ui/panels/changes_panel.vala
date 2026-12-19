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

        private static bool non_empty_string (GLib.Binding binding, GLib.Value from, ref GLib.Value to) {
            string? s = from.get_string ();
            to.set_boolean (s != null && s != "");
            return true;
        }
    }
}
