using NoGit.ViewModels;

namespace NoGit.UI {

    /** Binds the unified Commit Box panel fragment (branch pill, composer, amend, push-after-commit). */
    internal class CommitBoxPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            string p = ctx.prefix;
            ViewHelpers.convert_to_subtoolbar (ctx.builder, "%s_commit_toolbar".printf (p), null, null, false);

            var branch_lbl = ctx.builder.get_object ("%s_commit_branch_label".printf (p)) as Gtk.Label;
            if (branch_lbl != null && ctx.status_vm != null) {
                ctx.status_vm.bind_property ("commit-branch", branch_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }

            if (ctx.commit_box_vm == null) {
                return;
            }

            CommitBoxBinder.bind (
                ctx.builder,
                ctx.window,
                ctx.commit_box_vm,
                "%s_commit_text".printf (p),
                "%s_commit_amend_check".printf (p),
                "%s_commit_btn".printf (p),
                "%s_commit_status_box".printf (p),
                "%s_commit_status_label".printf (p),
                "%s_commit_settings_btn".printf (p)
            );

            var push_chk = ctx.builder.get_object ("%s_commit_push_check".printf (p)) as Gtk.CheckButton;
            if (push_chk != null) {
                ctx.commit_box_vm.bind_property (
                    "push-after-commit",
                    push_chk,
                    "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }

            if (ctx.window != null) {
                var win_ref = new WeakWindowRef (ctx.window);
                ctx.commit_box_vm.commit_and_push_requested.connect ((src, oid) => {
                    RemoteActions.trigger_push_after_commit (
                        win_ref.get_window (),
                        src.session,
                        oid
                    );
                });
            }
        }
    }
}
