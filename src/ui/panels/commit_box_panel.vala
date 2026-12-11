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

            var ai_btn = ctx.builder.get_object ("%s_commit_ai_btn".printf (p)) as Gtk.Button;
            if (ai_btn != null) {
                if (ctx.window != null && ctx.view_context != null && ctx.view_context.services != null) {
                    CommitBoxBinder.bind_ai_provider_visibility (
                        ai_btn, ctx.window, ctx.view_context.services
                    );
                    var win_ref = new WeakWindowRef (ctx.window);
                    var vm_ref = new WeakObjectRef (ctx.commit_box_vm);
                    var svc_ref = new WeakObjectRef (ctx.view_context.services);
                    ai_btn.clicked.connect (() => {
                        var v = vm_ref.get_obj () as CommitBoxViewModel;
                        var s = svc_ref.get_obj () as NoGit.Services.AppServices;
                        if (v == null || s == null) {
                            return;
                        }
                        if (v.generating_message) {
                            v.cancel_generate ();
                            return;
                        }
                        run_ai_generate.begin (win_ref.get_window (), s, v);
                    });
                } else {
                    ai_btn.set_visible (false);
                }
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

        private static async void run_ai_generate (
            Gtk.Window? parent,
            NoGit.Services.AppServices services,
            CommitBoxViewModel vm
        ) {
            NoGit.Core.AgentProviderId prov;
            string prompt;
            if (yield CommitBoxBinder.prepare_ai_commit_prompt (parent, services, vm.session, out prov, out prompt)) {
                yield vm.generate_message_async (services.agents, prov, prompt);
                if (vm.generate_error != null && vm.generate_error != "") {
                    yield Confirm.inform (parent, _("Generate Commit Message"), vm.generate_error);
                }
            }
        }
    }
}
