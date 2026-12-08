using NoGit.Core;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Commit dialog view: binds dialogs_workflow.ui#dialog_commit to a CommitDialogViewModel.
     * All state (mode, checked files, message, summary, button sensitivity) lives in the view model.
     */
    public class CommitDialogView : View {
        public CommitDialogViewModel? view_model { get; private set; }

        protected override void configure () {
            if (context != null && context.session != null) {
                var settings = context.services != null ? context.services.settings : null;
                view_model = new CommitDialogViewModel.for_session (context.session, settings);
            } else {
                view_model = new CommitDialogViewModel (
                    SampleRepository.commit_local_entries (),
                    SampleRepository.commit_staged_entries ()
                );
            }
            bind_widgets (builder, window, view_model, context);
        }

        /* Static on purpose: closures created here must not capture the view (see View). */
        private static void bind_widgets (Gtk.Builder builder, Gtk.Window window,
                                          CommitDialogViewModel vm, ViewContext? ctx) {
            var radio_staged = builder.get_object ("commit_radio_staged") as Gtk.CheckButton;
            var count_lbl = builder.get_object ("commit_count_label") as Gtk.Label;
            var files_list = builder.get_object ("commit_files_list") as Gtk.ListView;
            var msg_view = builder.get_object ("commit_message_view") as Gtk.TextView;
            var ok_btn = builder.get_object ("commit_ok_btn") as Gtk.Button;
            var push_btn = builder.get_object ("commit_push_btn") as Gtk.Button;
            var more_chk = builder.get_object ("commit_more_options_check") as Gtk.CheckButton;
            var more_rev = builder.get_object ("commit_more_options_revealer") as Gtk.Revealer;
            var amend_chk = builder.get_object ("commit_amend_check") as Gtk.CheckButton;
            var amend_note_lbl = builder.get_object ("commit_amend_note_label") as Gtk.Label;
            var signoff_chk = builder.get_object ("commit_signoff_check") as Gtk.CheckButton;
            var noverify_chk = builder.get_object ("commit_noverify_check") as Gtk.CheckButton;
            var author_entry = builder.get_object ("commit_author_entry") as Gtk.Entry;
            var author_err_lbl = builder.get_object ("commit_author_error_label") as Gtk.Label;
            var err_box = builder.get_object ("commit_error_box") as Gtk.Widget;
            var err_lbl = builder.get_object ("commit_error_label") as Gtk.Label;
            var settings_btn = builder.get_object ("commit_repo_settings_btn") as Gtk.Button;
            var history_btn = builder.get_object ("commit_history_btn") as Gtk.MenuButton;

            window.insert_action_group ("dialog", vm.actions);

            if (files_list != null) {
                bind_files_list (files_list, vm);
            }
            if (count_lbl != null) {
                vm.bind_property ("summary-text", count_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (ok_btn != null) {
                vm.bind_property ("can-commit", ok_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            }
            if (push_btn != null) {
                vm.bind_property ("can-commit", push_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            }
            if (radio_staged != null) {
                vm.bind_property (
                    "staged-mode", radio_staged, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (msg_view != null) {
                CommitBoxBinder.bind_text_view (msg_view, vm, "message");
            }
            if (amend_chk != null) {
                vm.bind_property (
                    "amend", amend_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
                vm.bind_property ("can-amend", amend_chk, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            }
            if (amend_note_lbl != null) {
                bind_amend_note (amend_note_lbl, vm);
            }
            if (more_chk != null) {
                vm.bind_property (
                    "more-options", more_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (more_rev != null) {
                vm.bind_property ("more-options", more_rev, "reveal-child", GLib.BindingFlags.SYNC_CREATE);
            }
            if (signoff_chk != null) {
                vm.bind_property (
                    "sign-off", signoff_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (noverify_chk != null) {
                vm.bind_property (
                    "no-verify", noverify_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (author_entry != null) {
                vm.bind_property (
                    "author", author_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (author_err_lbl != null) {
                bind_author_error (author_err_lbl, vm);
            }
            if (settings_btn != null) {
                CommitBoxBinder.wire_repo_settings_button (settings_btn, window);
            }
            if (err_box != null && err_lbl != null) {
                bind_dialog_error (err_box, err_lbl, settings_btn, vm);
            }
            if (history_btn != null) {
                bind_history_menu (history_btn, vm);
            }
            bind_generate_controls (builder, window, vm, ctx);

            ViewHelpers.wire_close_button (builder, "commit_cancel_btn", window);
            if (vm.session == null) {
                ViewHelpers.wire_close_button (builder, "commit_ok_btn", window);
                ViewHelpers.wire_close_button (builder, "commit_push_btn", window);
            } else {
                if (ok_btn != null) {
                    wire_commit_submit (ok_btn, vm);
                }
                if (push_btn != null) {
                    wire_commit_and_push_submit (push_btn, vm);
                }
                wire_commit_and_push_action (window, vm);
                close_on_commit_succeeded (window, vm);
            }
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void wire_commit_submit (Gtk.Button btn, CommitDialogViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            btn.clicked.connect (() => {
                var target = vm_ref.get_obj () as CommitDialogViewModel;
                if (target != null) {
                    target.commit.begin ();
                }
            });
        }

        private static void wire_commit_and_push_submit (Gtk.Button btn, CommitDialogViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            btn.clicked.connect (() => {
                var target = vm_ref.get_obj () as CommitDialogViewModel;
                if (target != null) {
                    target.commit_and_push.begin ();
                }
            });
        }

        private static void wire_commit_and_push_action (Gtk.Window window, CommitDialogViewModel vm) {
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            vm.commit_and_push_succeeded.connect ((oid) => {
                var w = win_ref.get_window ();
                var target = vm_ref.get_obj () as CommitDialogViewModel;
                var session = (target != null) ? target.session : null;
                if (session != null) {
                    Gtk.Window? parent = (w != null) ? (w.get_transient_for () ?? w) : null;
                    RemoteActions.trigger_push_after_commit (parent, session, oid);
                }
            });
        }

        private static void close_on_commit_succeeded (Gtk.Window window, CommitDialogViewModel vm) {
            var win_ref = new WeakWindowRef (window);
            var sess_ref = new WeakObjectRef (vm.session);
            window.notify["transient-for"].connect (() => {
                var w = win_ref.get_window ();
                var tr = (w != null) ? (w.get_transient_for () as Gtk.Window) : null;
                if (w != null && tr != null) {
                    w.set_data<WeakWindowRef> ("nogit-parent-ref", new WeakWindowRef (tr));
                }
            });
            vm.commit_succeeded.connect (() => {
                var w = win_ref.get_window ();
                if (w != null) {
                    var tr = w.get_transient_for () as Gtk.Window;
                    if (tr != null && w.get_data<WeakWindowRef> ("nogit-parent-ref") == null) {
                        w.set_data<WeakWindowRef> ("nogit-parent-ref", new WeakWindowRef (tr));
                    }
                    w.close ();
                }
            });
            vm.continue_sequence_offered.connect ((op_word, commits_left) => {
                var w = win_ref.get_window ();
                var p_ref = (w != null) ? w.get_data<WeakWindowRef> ("nogit-parent-ref") : null;
                var p = (p_ref != null) ? p_ref.get_window () : null;
                var s = sess_ref.get_obj () as NoGit.Services.RepositorySession;
                if (s != null) {
                    offer_continue_sequence.begin (p, s, op_word, commits_left);
                }
            });
        }

        private static async void offer_continue_sequence (
            Gtk.Window? parent,
            NoGit.Services.RepositorySession session,
            string op_word,
            int commits_left
        ) {
            string title = (op_word == "cherry-pick") ? "Continue Cherry-Pick?" : "Continue Revert?";
            string body = "Continue the %s (%d %s left)?".printf (
                op_word, commits_left, commits_left == 1 ? "commit" : "commits"
            );
            bool go = yield Confirm.ask (parent, title, body, _("Continue"), _("Later"));
            if (go) {
                yield HistoryCommands.execute_continue_operation (session);
            }
        }

        private static void bind_amend_note (Gtk.Label lbl, CommitDialogViewModel vm) {
            var lbl_ref = new WeakObjectRef (lbl);
            var vm_ref = new WeakObjectRef (vm);
            vm.notify["amend-note"].connect (() => {
                update_amend_note (lbl_ref.get_obj () as Gtk.Label, vm_ref.get_obj () as CommitDialogViewModel);
            });
            vm.notify["state-note"].connect (() => {
                update_amend_note (lbl_ref.get_obj () as Gtk.Label, vm_ref.get_obj () as CommitDialogViewModel);
            });
            update_amend_note (lbl, vm);
        }

        private static void update_amend_note (Gtk.Label? lbl, CommitDialogViewModel? vm) {
            if (lbl == null || vm == null) {
                return;
            }
            // Conflicts / concluding a merge take precedence over the amend note.
            string? text = (vm.state_note != null && vm.state_note != "") ? vm.state_note : vm.amend_note;
            bool show = text != null && text != "";
            lbl.set_label (show ? text : "");
            lbl.set_visible (show);
        }

        private static void bind_author_error (Gtk.Label lbl, CommitDialogViewModel vm) {
            var lbl_ref = new WeakObjectRef (lbl);
            var vm_ref = new WeakObjectRef (vm);
            vm.notify["author-error"].connect (() => {
                update_author_error (lbl_ref.get_obj () as Gtk.Label, vm_ref.get_obj () as CommitDialogViewModel);
            });
            update_author_error (lbl, vm);
        }

        private static void update_author_error (Gtk.Label? lbl, CommitDialogViewModel? vm) {
            if (lbl == null || vm == null) {
                return;
            }
            bool show = vm.author_error != null && vm.author_error != "";
            lbl.set_label (show ? vm.author_error : "");
            lbl.set_visible (show);
        }

        private static void bind_dialog_error (
            Gtk.Widget box,
            Gtk.Label lbl,
            Gtk.Button? settings_btn,
            CommitDialogViewModel vm
        ) {
            var box_ref = new WeakObjectRef (box);
            var lbl_ref = new WeakObjectRef (lbl);
            var btn_ref = new WeakObjectRef (settings_btn);
            var vm_ref = new WeakObjectRef (vm);
            vm.notify["commit-error"].connect (() => {
                update_dialog_error (
                    box_ref.get_obj () as Gtk.Widget,
                    lbl_ref.get_obj () as Gtk.Label,
                    btn_ref.get_obj () as Gtk.Button,
                    vm_ref.get_obj () as CommitDialogViewModel
                );
            });
            vm.notify["identity-missing"].connect (() => {
                update_dialog_error (
                    box_ref.get_obj () as Gtk.Widget,
                    lbl_ref.get_obj () as Gtk.Label,
                    btn_ref.get_obj () as Gtk.Button,
                    vm_ref.get_obj () as CommitDialogViewModel
                );
            });
            update_dialog_error (box, lbl, settings_btn, vm);
        }

        private static void update_dialog_error (
            Gtk.Widget? box,
            Gtk.Label? lbl,
            Gtk.Button? settings_btn,
            CommitDialogViewModel? vm
        ) {
            if (box == null || lbl == null || vm == null) {
                return;
            }
            if (vm.identity_missing) {
                lbl.set_label (_("Configure user.name and user.email before committing."));
                if (settings_btn != null) {
                    settings_btn.set_visible (true);
                }
                box.set_visible (true);
            } else if (vm.commit_error != null && vm.commit_error != "") {
                lbl.set_label (vm.commit_error);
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

        private static void bind_history_menu (Gtk.MenuButton btn, CommitDialogViewModel vm) {
            var btn_ref = new WeakObjectRef (btn);
            var vm_ref = new WeakObjectRef (vm);
            vm.history_changed.connect (() => {
                rebuild_history_popover (
                    btn_ref.get_obj () as Gtk.MenuButton,
                    vm_ref.get_obj () as CommitDialogViewModel
                );
            });
            rebuild_history_popover (btn, vm);
        }

        private static void rebuild_history_popover (Gtk.MenuButton? btn, CommitDialogViewModel? vm) {
            if (btn == null || vm == null) {
                return;
            }
            if (vm.session == null || vm.message_history.size == 0) {
                btn.set_visible (false);
                btn.set_popover (null);
                return;
            }
            var pop = new Gtk.Popover ();
            var vbox = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            vbox.set_margin_top (4);
            vbox.set_margin_bottom (4);
            vbox.set_margin_start (4);
            vbox.set_margin_end (4);

            var pop_ref = new WeakObjectRef (pop);
            var vm_ref = new WeakObjectRef (vm);
            foreach (string msg in vm.message_history) {
                var item_btn = new Gtk.Button ();
                item_btn.add_css_class ("flat");
                var lbl = Widgets.make_label (msg, null, 0.0f, true, Pango.EllipsizeMode.END, false, 60);
                item_btn.set_child (lbl);
                string captured = msg;
                item_btn.clicked.connect (() => {
                    var target_vm = vm_ref.get_obj () as CommitDialogViewModel;
                    if (target_vm != null) {
                        target_vm.message = captured;
                    }
                    var p = pop_ref.get_obj () as Gtk.Popover;
                    if (p != null) {
                        p.popdown ();
                    }
                });
                vbox.append (item_btn);
            }
            var scroller = new Gtk.ScrolledWindow ();
            scroller.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
            scroller.set_max_content_height (260);
            scroller.set_propagate_natural_height (true);
            scroller.set_child (vbox);
            pop.set_child (scroller);
            btn.set_popover (pop);
            btn.set_visible (true);
        }

        /*
         * Each closure gets its own helper so it captures only what it needs: closures created
         * in one Vala scope share a block, and a shared block would let the files store's
         * handler keep the view model alive (vm -> files -> handler -> block -> vm).
         */
        private static void bind_files_list (Gtk.ListView list, CommitDialogViewModel vm) {
            Widgets.disable_horizontal_scroll (list);
            var sel = new Gtk.SingleSelection (vm.files);
            sel.autoselect = false;
            sel.can_unselect = true;

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = new Widgets.FileRowSlot (74, -1, 190, false, true, true, 0.0f);
                Widgets.attach_file_row_slot (item, slot);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = Widgets.file_row_slot_of (item);
                var row = item.get_item () as CommitFileItem;
                if (slot == null || row == null) {
                    return;
                }
                slot.bind_values (
                    row.name,
                    "",
                    row.relative_dir,
                    icon_for_status (row.status),
                    row.position % 2 == 1
                );
                if (slot.check != null) {
                    slot.check_binding = row.bind_property (
                        "checked", slot.check, "active",
                        GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                    );
                }
            });
            factory.unbind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = Widgets.file_row_slot_of (item);
                if (slot != null && slot.check_binding != null) {
                    slot.check_binding.unbind ();
                    slot.check_binding = null;
                }
            });
            list.set_factory (factory);
            list.set_model (sel);
            var sel_ref = new WeakObjectRef (sel);
            vm.files.items_changed.connect (() => {
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                if (s != null && s.get_n_items () > 0) {
                    s.set_selected (0);
                }
            });
            if (sel.get_n_items () > 0) {
                sel.set_selected (0);
            }
        }

        private static string icon_for_status (FileStatus status) {
            switch (status) {
                case FileStatus.ADDED:
                    return "sg-file-added-symbolic";
                case FileStatus.UNTRACKED:
                    return "sg-file-untracked-symbolic";
                case FileStatus.DELETED:
                case FileStatus.RENAMED:
                    return "sg-file-removed-symbolic";
                case FileStatus.UNMERGED:
                    return "sg-file-conflict-symbolic";
                default:
                    return "sg-file-modified-symbolic";
            }
        }

        private static void bind_generate_controls (
            Gtk.Builder builder,
            Gtk.Window window,
            CommitDialogViewModel vm,
            ViewContext? ctx
        ) {
            var gen_btn = builder.get_object ("commit_generate_btn") as Gtk.Button;
            var gen_err_lbl = builder.get_object ("commit_gen_error_label") as Gtk.Label;
            if (gen_btn == null) {
                return;
            }
            var services = (ctx != null) ? ctx.services : null;
            if (services == null || vm.session == null) {
                gen_btn.set_visible (false);
                return;
            }

            var btn_ref = new WeakObjectRef (gen_btn);
            var svc_ref = new WeakObjectRef (services);
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);

            bool show = PromptPresets.active_provider (services.agents, services.settings) != null;
            gen_btn.set_visible (show);
            vm.bind_property ("generate-button-label", gen_btn, "label", GLib.BindingFlags.SYNC_CREATE);

            ulong set_sig = services.settings.changed.connect ((key) => {
                var b = btn_ref.get_obj () as Gtk.Button;
                var s = svc_ref.get_obj () as NoGit.Services.AppServices;
                if (b != null && s != null && (key == "ai-providers-enabled" || key == "ai-default-provider")) {
                    b.set_visible (PromptPresets.active_provider (s.agents, s.settings) != null);
                }
            });
            ((Gtk.Widget) window).destroy.connect (() => {
                var s = svc_ref.get_obj () as NoGit.Services.AppServices;
                if (s != null && set_sig != 0) {
                    s.settings.disconnect (set_sig);
                    set_sig = 0;
                }
            });

            if (gen_err_lbl != null) {
                var err_ref = new WeakObjectRef (gen_err_lbl);
                vm.notify["generate-error"].connect (() => {
                    var l = err_ref.get_obj () as Gtk.Label;
                    var v = vm_ref.get_obj () as CommitDialogViewModel;
                    if (l != null && v != null) {
                        bool has_err = (v.generate_error != null && v.generate_error != "");
                        l.set_label (has_err ? v.generate_error : "");
                        l.set_visible (has_err);
                    }
                });
            }

            vm.notify["pending-generated-message"].connect (() => {
                var v = vm_ref.get_obj () as CommitDialogViewModel;
                var b = btn_ref.get_obj () as Gtk.Button;
                if (v == null || b == null) {
                    return;
                }
                if (v.pending_generated_message != null && v.pending_generated_message != "") {
                    var pop = ensure_gen_popover (b, v);
                    pop.popup ();
                } else {
                    var pop = b.get_data<Gtk.Popover> ("nogit-gen-pop");
                    if (pop != null) {
                        pop.popdown ();
                    }
                }
            });

            gen_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as CommitDialogViewModel;
                var s = svc_ref.get_obj () as NoGit.Services.AppServices;
                var w = win_ref.get_window ();
                if (v == null || s == null || v.session == null) {
                    return;
                }
                if (v.generating_message) {
                    v.cancel_generate ();
                    return;
                }
                trigger_generate_flow.begin (w, s, v);
            });
        }

        private static Gtk.Popover ensure_gen_popover (Gtk.Button gen_btn, CommitDialogViewModel vm) {
            var existing = gen_btn.get_data<Gtk.Popover> ("nogit-gen-pop");
            if (existing != null) {
                return existing;
            }
            var pop = new Gtk.Popover ();
            pop.set_parent (gen_btn);
            gen_btn.set_data<Gtk.Popover> ("nogit-gen-pop", pop);

            var pbox = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            pbox.set_margin_top (6);
            pbox.set_margin_bottom (6);
            pbox.set_margin_start (8);
            pbox.set_margin_end (8);
            var use_btn = new Gtk.Button.with_label (_("Use generated message"));
            use_btn.add_css_class ("sg-primary-btn");
            var disc_btn = new Gtk.Button.with_label (_("Dismiss"));
            pbox.append (use_btn);
            pbox.append (disc_btn);
            pop.set_child (pbox);

            var vm_ref = new WeakObjectRef (vm);
            var btn_ref = new WeakObjectRef (gen_btn);
            use_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as CommitDialogViewModel;
                var b = btn_ref.get_obj () as Gtk.Button;
                if (v != null) {
                    v.accept_pending_generated_message ();
                }
                var p = (b != null) ? b.get_data<Gtk.Popover> ("nogit-gen-pop") : null;
                if (p != null) {
                    p.popdown ();
                }
            });
            disc_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as CommitDialogViewModel;
                var b = btn_ref.get_obj () as Gtk.Button;
                if (v != null) {
                    v.dismiss_pending_generated_message ();
                }
                var p = (b != null) ? b.get_data<Gtk.Popover> ("nogit-gen-pop") : null;
                if (p != null) {
                    p.popdown ();
                }
            });
            ((Gtk.Widget) gen_btn).destroy.connect (() => {
                var b = btn_ref.get_obj () as Gtk.Button;
                if (b != null) {
                    var p = b.get_data<Gtk.Popover> ("nogit-gen-pop");
                    if (p != null) {
                        p.unparent ();
                        b.set_data<Gtk.Popover?> ("nogit-gen-pop", null);
                    }
                }
            });
            return pop;
        }

        private static async void trigger_generate_flow (
            Gtk.Window? parent,
            NoGit.Services.AppServices services,
            CommitDialogViewModel vm
        ) {
            var prov = PromptPresets.active_provider (services.agents, services.settings);
            if (prov == null || vm.session == null) {
                return;
            }
            try {
                var preview = yield PromptPresets.build_commit_message_preview (
                    vm.session, services.settings, null
                );
                if (PromptPresets.needs_preset_consent (services.settings, PromptPresetId.COMMIT_MESSAGE)) {
                    var res = yield Confirm.ask_with_option (
                        parent,
                        "Generate Commit Message?",
                        preview.consent_body (),
                        "Don't ask again for this preset",
                        false,
                        "Send",
                        "Cancel"
                    );
                    if (!res.confirmed) {
                        return;
                    }
                    PromptPresets.confirm_preset (services.settings, PromptPresetId.COMMIT_MESSAGE, res.option_checked);
                }
                yield vm.generate_message_async (services.agents, prov, preview.prompt);
            } catch (GLib.Error e) {
                yield Confirm.inform (parent, _("Generate Commit Message"), e.message);
            }
        }
    }
}
