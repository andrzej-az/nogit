using NoGit.Core;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Binds embedded commit boxes (Working Tree and Standard Local Files) and shared commit UI
     * pieces (TextView bidirectional binding, amend note/error status banner, Repo Settings link).
     * Static helpers keep all closures narrow and weak so destroyed windows finalize cleanly.
     */
    public class CommitBoxBinder : GLib.Object {

        public static void bind (
            Gtk.Builder builder,
            Gtk.Window window,
            CommitBoxViewModel vm,
            string text_view_id,
            string amend_check_id,
            string commit_btn_id,
            string status_box_id,
            string status_label_id,
            string settings_btn_id
        ) {
            var tv = builder.get_object (text_view_id) as Gtk.TextView;
            if (tv != null) {
                bind_text_view (tv, vm, "message");
                var vm_ref = new WeakObjectRef (vm);
                var keys = new Gtk.ShortcutController ();
                keys.set_scope (Gtk.ShortcutScope.LOCAL);
                keys.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
                var trigger = Gtk.ShortcutTrigger.parse_string ("<Control>Return");
                if (trigger != null) {
                    keys.add_shortcut (new Gtk.Shortcut (trigger, new Gtk.CallbackAction ((w, args) => {
                        var v = vm_ref.get_obj () as CommitBoxViewModel;
                        if (v != null && v.can_commit) {
                            v.commit.begin ();
                            return true;
                        }
                        return false;
                    })));
                    tv.add_controller (keys);
                }
            }

            var amend_chk = builder.get_object (amend_check_id) as Gtk.CheckButton;
            if (amend_chk != null) {
                vm.bind_property (
                    "amend", amend_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
                vm.bind_property ("can-amend", amend_chk, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            }

            var commit_btn = builder.get_object (commit_btn_id) as Gtk.Button;
            if (commit_btn != null) {
                vm.bind_property ("can-commit", commit_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                wire_commit_button (commit_btn, vm);
            }

            var status_box = builder.get_object (status_box_id) as Gtk.Widget;
            var status_lbl = builder.get_object (status_label_id) as Gtk.Label;
            var settings_btn = builder.get_object (settings_btn_id) as Gtk.Button;
            if (settings_btn != null) {
                wire_repo_settings_button (settings_btn, window);
            }
            if (status_box != null && status_lbl != null) {
                bind_box_status (status_box, status_lbl, settings_btn, vm);
            }
        }

        public static void bind_text_view (Gtk.TextView tv, GLib.Object vm, string prop_name = "message") {
            var buf = tv.get_buffer ();
            string initial = "";
            vm.get (prop_name, out initial);
            buf.set_data<bool> ("nogit-tv-syncing", true);
            buf.set_text (initial ?? "", -1);
            buf.set_data<bool> ("nogit-tv-syncing", false);

            forward_buffer_to_vm (buf, vm, prop_name);
            forward_vm_to_buffer (vm, buf, prop_name);
        }

        private static void forward_buffer_to_vm (Gtk.TextBuffer buf, GLib.Object vm, string prop_name) {
            var vm_ref = new WeakObjectRef (vm);
            buf.changed.connect ((b) => {
                if (b.get_data<bool> ("nogit-tv-syncing")) {
                    return;
                }
                var target = vm_ref.get_obj ();
                if (target == null) {
                    return;
                }
                Gtk.TextIter s;
                Gtk.TextIter e;
                b.get_bounds (out s, out e);
                string text = b.get_text (s, e, false);
                b.set_data<bool> ("nogit-tv-syncing", true);
                target.set (prop_name, text);
                b.set_data<bool> ("nogit-tv-syncing", false);
            });
        }

        private static void forward_vm_to_buffer (GLib.Object vm, Gtk.TextBuffer buf, string prop_name) {
            var buf_ref = new WeakObjectRef (buf);
            vm.notify[prop_name].connect ((src, _pspec) => {
                var target_buf = buf_ref.get_obj () as Gtk.TextBuffer;
                if (target_buf == null || target_buf.get_data<bool> ("nogit-tv-syncing")) {
                    return;
                }
                string? new_text = null;
                src.get (prop_name, out new_text);
                string desired = new_text ?? "";
                Gtk.TextIter s;
                Gtk.TextIter e;
                target_buf.get_bounds (out s, out e);
                string current = target_buf.get_text (s, e, false);
                if (current != desired) {
                    target_buf.set_data<bool> ("nogit-tv-syncing", true);
                    target_buf.set_text (desired, -1);
                    target_buf.set_data<bool> ("nogit-tv-syncing", false);
                }
            });
        }

        private static void wire_commit_button (Gtk.Button btn, CommitBoxViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            btn.clicked.connect (() => {
                var target = vm_ref.get_obj () as CommitBoxViewModel;
                if (target != null) {
                    target.commit.begin ();
                }
            });
        }

        public static void wire_repo_settings_button (Gtk.Button btn, Gtk.Window window) {
            var win_ref = new WeakWindowRef (window);
            btn.clicked.connect (() => {
                var w = win_ref.get_window ();
                if (w != null) {
                    View.open_from (w, "repo_settings", true);
                }
            });
        }

        private static void bind_box_status (
            Gtk.Widget box,
            Gtk.Label lbl,
            Gtk.Button? settings_btn,
            CommitBoxViewModel vm
        ) {
            var box_ref = new WeakObjectRef (box);
            var lbl_ref = new WeakObjectRef (lbl);
            var btn_ref = new WeakObjectRef (settings_btn);
            var vm_ref = new WeakObjectRef (vm);

            string[] props = { "amend", "amend-note", "commit-error", "identity-missing", "conflict-count" };
            foreach (string p in props) {
                vm.notify[p].connect (() => {
                    update_box_status (
                        box_ref.get_obj () as Gtk.Widget,
                        lbl_ref.get_obj () as Gtk.Label,
                        btn_ref.get_obj () as Gtk.Button,
                        vm_ref.get_obj () as CommitBoxViewModel
                    );
                });
            }
            update_box_status (box, lbl, settings_btn, vm);
        }

        private static void update_box_status (
            Gtk.Widget? box,
            Gtk.Label? lbl,
            Gtk.Button? settings_btn,
            CommitBoxViewModel? vm
        ) {
            if (box == null || lbl == null || vm == null) {
                return;
            }
            if (vm.identity_missing) {
                lbl.set_label (_("Configure user.name and user.email before committing."));
                lbl.remove_css_class ("sg-muted");
                lbl.add_css_class ("error");
                if (settings_btn != null) {
                    settings_btn.set_visible (true);
                }
                box.set_visible (true);
            } else if (vm.conflict_count > 0) {
                lbl.set_label (ngettext (
                    "Resolve the conflicted file before committing.",
                    "Resolve the %u conflicted files before committing.",
                    vm.conflict_count
                ).printf (vm.conflict_count));
                lbl.remove_css_class ("sg-muted");
                lbl.add_css_class ("error");
                if (settings_btn != null) {
                    settings_btn.set_visible (false);
                }
                box.set_visible (true);
            } else if (vm.commit_error != null && vm.commit_error != "") {
                lbl.set_label (vm.commit_error);
                lbl.remove_css_class ("sg-muted");
                lbl.add_css_class ("error");
                if (settings_btn != null) {
                    settings_btn.set_visible (false);
                }
                box.set_visible (true);
            } else if (vm.amend && vm.amend_note != null && vm.amend_note != "") {
                lbl.set_label (vm.amend_note);
                lbl.remove_css_class ("error");
                lbl.add_css_class ("sg-muted");
                if (settings_btn != null) {
                    settings_btn.set_visible (false);
                }
                box.set_visible (true);
            } else {
                if (settings_btn != null) {
                    settings_btn.set_visible (false);
                }
                box.set_visible (false);
            }
        }

        /** Binds AI Generate button visibility to configured provider availability. */
        public static void bind_ai_provider_visibility (
            Gtk.Button btn,
            AppServices services
        ) {
            btn.set_visible (PromptPresets.active_provider (services.agents, services.settings) != null);
            var btn_ref = new WeakObjectRef (btn);
            var svc_ref = new WeakObjectRef (services);
            ulong set_sig = services.settings.changed.connect ((key) => {
                var b = btn_ref.get_obj () as Gtk.Button;
                var s = svc_ref.get_obj () as AppServices;
                if (b != null && s != null && (key == "ai-providers-enabled" || key == "ai-default-provider")) {
                    b.set_visible (PromptPresets.active_provider (s.agents, s.settings) != null);
                }
            });
            // Tied to the button, not the window: main windows are re-hosted on repository and type
            // switches (the window lives on, the button does not), so a window-level disconnect would
            // leave one settings handler behind per switch.
            btn.destroy.connect (() => {
                var s = svc_ref.get_obj () as AppServices;
                if (s != null && set_sig != 0) {
                    s.settings.disconnect (set_sig);
                    set_sig = 0;
                }
            });
        }

        /** Resolves active AI provider and requests one-time preset consent before generation. */
        public static async bool prepare_ai_commit_prompt (
            Gtk.Window? parent,
            AppServices services,
            RepositorySession session,
            out AgentProviderId provider,
            out string prompt
        ) {
            provider = AgentProviderId.CLAUDE_CODE;
            prompt = "";
            var active = PromptPresets.active_provider (services.agents, services.settings);
            if (active == null) {
                return false;
            }
            provider = (AgentProviderId) active;
            try {
                var preview = yield PromptPresets.build_commit_message_preview (
                    session, services.settings, null
                );
                if (PromptPresets.needs_preset_consent (services.settings, PromptPresetId.COMMIT_MESSAGE)) {
                    var res = yield Confirm.ask_with_option (
                        parent,
                        _("Generate Commit Message?"),
                        preview.consent_body (),
                        _("Don't ask again for this preset"),
                        false,
                        _("Send"),
                        _("Cancel")
                    );
                    if (!res.confirmed) {
                        return false;
                    }
                    PromptPresets.confirm_preset (
                        services.settings, PromptPresetId.COMMIT_MESSAGE, res.option_checked
                    );
                }
                prompt = preview.prompt;
                return true;
            } catch (GLib.Error e) {
                yield Confirm.inform (parent, _("Generate Commit Message"), e.message);
                return false;
            }
        }
    }
}
