using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * First-run wizard (Steps 1–3): Git executable check, Main Window Style & Theme,
     * and optional global Git Identity setup with explicit confirmation.
     */
    public class WelcomeWizardView : View {
        public WelcomeWizardViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new WelcomeWizardViewModel (context.services.settings,
                                                     screen_id == "welcome_wizard_revisit");
            if (context.services != null && !context.services.in_memory) {
                view_model.probe_environment_async.begin (context.services);
            }
            bind_widgets (builder, window, context.services, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        public void show_step (int step) {
            if (view_model != null) {
                view_model.step_index = step.clamp (1, 3);
            }
        }

        private static void bind_widgets (
            Gtk.Builder builder,
            Gtk.Window window,
            AppServices? services,
            WelcomeWizardViewModel vm
        ) {
            var stack = builder.get_object ("welcome_steps_stack") as Gtk.Stack;
            var step_lbl = builder.get_object ("welcome_step_label") as Gtk.Label;
            var back_btn = builder.get_object ("welcome_back_btn") as Gtk.Button;
            var next_btn = builder.get_object ("welcome_next_btn") as Gtk.Button;
            var finish_btn = builder.get_object ("welcome_finish_btn") as Gtk.Button;
            var skip_btn = builder.get_object ("welcome_skip_btn") as Gtk.Button;

            if (stack != null) {
                stack.add_named (build_step1_page (window, vm), "step1_git");
                stack.add_named (build_step3_page (vm), "step3_identity");
                stack.set_visible_child_name ("step2_style");
            }
            vm.step_index = 2;

            bind_card (builder, "welcome_card_standard", MainWindowStyle.STANDARD, vm);
            bind_card (builder, "welcome_card_log", MainWindowStyle.LOG, vm);
            bind_card (builder, "welcome_card_working_tree", MainWindowStyle.WORKING_TREE, vm);

            var theme = builder.get_object ("welcome_theme_dropdown") as Gtk.DropDown;
            if (theme != null) {
                vm.bind_property ("theme-index", theme, "selected",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }

            var vm_ref = new WeakObjectRef (vm);
            var st_ref = new WeakObjectRef (stack);
            var sl_ref = new WeakObjectRef (step_lbl);
            var b_ref = new WeakObjectRef (back_btn);
            var n_ref = new WeakObjectRef (next_btn);
            var f_ref = new WeakObjectRef (finish_btn);
            var sk_ref = new WeakObjectRef (skip_btn);
            var svc_ref = new WeakObjectRef (services);
            var win_ref = new WeakWindowRef (window);

            // Closing the window by any route (close button, Escape) counts as done.
            ulong dismiss_id = window.close_request.connect (() => {
                var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                // Only the first run counts a close as done. In REVISIT, closing cancels the changes.
                if (v != null && !v.revisit) {
                    v.dismiss ();
                }
                return false;
            });
            WindowAttachments.of (window).track_handler (window, dismiss_id);

            vm.notify["step-index"].connect (() => {
                sync_step_ui (
                    vm_ref.get_obj () as WelcomeWizardViewModel,
                    st_ref.get_obj () as Gtk.Stack,
                    sl_ref.get_obj () as Gtk.Label,
                    b_ref.get_obj () as Gtk.Button,
                    n_ref.get_obj () as Gtk.Button,
                    f_ref.get_obj () as Gtk.Button,
                    sk_ref.get_obj () as Gtk.Button
                );
            });
            vm.notify["git-valid"].connect (() => {
                var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                if (v != null && !v.git_valid) {
                    v.step_index = 1;
                }
                sync_step_ui (
                    v,
                    st_ref.get_obj () as Gtk.Stack,
                    sl_ref.get_obj () as Gtk.Label,
                    b_ref.get_obj () as Gtk.Button,
                    n_ref.get_obj () as Gtk.Button,
                    f_ref.get_obj () as Gtk.Button,
                    sk_ref.get_obj () as Gtk.Button
                );
            });
            vm.notify["needs-identity-step"].connect (() => {
                sync_step_ui (
                    vm_ref.get_obj () as WelcomeWizardViewModel,
                    st_ref.get_obj () as Gtk.Stack,
                    sl_ref.get_obj () as Gtk.Label,
                    b_ref.get_obj () as Gtk.Button,
                    n_ref.get_obj () as Gtk.Button,
                    f_ref.get_obj () as Gtk.Button,
                    sk_ref.get_obj () as Gtk.Button
                );
            });

            if (back_btn != null) {
                back_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                    if (v != null && v.step_index > 1) {
                        v.step_index--;
                    }
                });
            }
            if (next_btn != null) {
                next_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                    if (v == null) return;
                    if (v.step_index == 1 && v.git_valid) {
                        v.step_index = 2;
                    } else if (v.step_index == 2) {
                        if (v.needs_identity_step) {
                            v.step_index = 3;
                        } else {
                            v.finish ();
                        }
                    }
                });
            }
            if (skip_btn != null) {
                skip_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                    if (v != null) {
                        v.finish ();
                    }
                });
            }
            if (finish_btn != null) {
                finish_btn.clicked.connect (() => {
                    finish_flow.begin (
                        win_ref.get_window (),
                        svc_ref.get_obj () as AppServices,
                        vm_ref.get_obj () as WelcomeWizardViewModel
                    );
                });
            }
            sync_step_ui (vm, stack, step_lbl, back_btn, next_btn, finish_btn, skip_btn);
            continue_to_repository_selection (vm, window);
        }

        private static async void finish_flow (
            Gtk.Window? win,
            AppServices? services,
            WelcomeWizardViewModel? vm
        ) {
            if (vm == null || !vm.git_valid) {
                return;
            }
            if (vm.step_index == 3 && vm.save_global_identity && services != null) {
                string n = vm.global_user_name.strip ();
                string e = vm.global_user_email.strip ();
                if (n != "" || e != "") {
                    bool ok = yield Confirm.ask (
                        win,
                        _("Write Global Git Identity?"),
                        vm.identity_confirm_message (),
                        _("Write Config"),
                        _("Cancel")
                    );
                    if (!ok) {
                        return;
                    }
                    bool wrote = yield vm.write_global_identity_async (services);
                    if (!wrote) {
                        yield Confirm.inform (
                            win,
                            _("Unable to Save Git Identity"),
                            vm.git_error ?? _("Failed to write global Git identity.")
                        );
                        return;
                    }
                }
            }
            vm.finish ();
        }

        private static void sync_step_ui (
            WelcomeWizardViewModel? vm,
            Gtk.Stack? stack,
            Gtk.Label? step_lbl,
            Gtk.Button? back_btn,
            Gtk.Button? next_btn,
            Gtk.Button? finish_btn,
            Gtk.Button? skip_btn
        ) {
            if (vm == null) return;
            string page = (vm.step_index == 1) ? "step1_git"
                : (vm.step_index == 3 ? "step3_identity" : "step2_style");
            if (stack != null && stack.get_child_by_name (page) != null) {
                stack.set_visible_child_name (page);
            }
            if (step_lbl != null) {
                if (vm.step_index == 1) step_lbl.set_label (_("Step 1 of 3 · Git Executable"));
                else if (vm.step_index == 2) step_lbl.set_label (_("Step 2 of 3 · Window & Appearance"));
                else step_lbl.set_label (_("Step 3 of 3 · Git Identity"));
            }
            if (back_btn != null) back_btn.set_sensitive (vm.step_index > 1);
            if (next_btn != null) {
                next_btn.set_visible (vm.step_index < 3);
                next_btn.set_sensitive (vm.git_valid);
            }
            if (finish_btn != null) finish_btn.set_sensitive (vm.git_valid);
            if (skip_btn != null) skip_btn.set_visible (vm.step_index == 3);
        }

        private static Gtk.Widget build_step1_page (Gtk.Window window, WelcomeWizardViewModel vm) {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            box.set_margin_top (24); box.set_margin_bottom (24);
            box.set_margin_start (24); box.set_margin_end (24);
            var h = new Gtk.Label (_("Step 1 — Verify Git Executable (>= 2.38)"));
            h.set_xalign (0);
            var desc = new Gtk.Label (_("NoGit requires Git 2.38 or later. Choose an executable if git is not on PATH."));
            desc.set_xalign (0); desc.set_wrap (true); desc.add_css_class ("sg-secondary");
            box.append (h); box.append (desc);

            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var entry = new Gtk.Entry ();
            entry.set_placeholder_text (_("Leave blank for 'git' from PATH"));
            entry.set_hexpand (true);
            vm.bind_property ("git-path", entry, "text",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var choose = new Gtk.Button.with_label (_("Choose…"));
            var check = new Gtk.Button.with_label (_("Check"));
            row.append (entry); row.append (choose); row.append (check);
            box.append (row);

            var ver_lbl = new Gtk.Label (vm.git_version_text);
            ver_lbl.set_xalign (0); ver_lbl.set_wrap (true);
            vm.bind_property ("git-version-text", ver_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            box.append (ver_lbl);

            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            check.clicked.connect (() => {
                var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                if (v != null) v.check_git_async.begin ();
            });
            choose.clicked.connect (() => {
                choose_git_exe.begin (win_ref.get_window (), vm_ref.get_obj () as WelcomeWizardViewModel);
            });
            return box;
        }

        private static async void choose_git_exe (Gtk.Window? parent, WelcomeWizardViewModel? vm) {
            if (parent == null || vm == null) return;
            var dlg = new Gtk.FileDialog ();
            try {
                var f = yield dlg.open (parent, null);
                if (f != null && f.get_path () != null) {
                    vm.git_path = f.get_path ();
                    yield vm.check_git_async ();
                }
            } catch (GLib.Error e) {
            }
        }

        private static Gtk.Widget build_step3_page (WelcomeWizardViewModel vm) {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            box.set_margin_top (24); box.set_margin_bottom (24);
            box.set_margin_start (24); box.set_margin_end (24);
            var h = new Gtk.Label (_("Step 3 — Git Identity"));
            h.set_xalign (0);
            var desc = new Gtk.Label (_("Git records your name and email on commits. Global ~/.gitconfig is modified only if you opt in below."));
            desc.set_xalign (0); desc.set_wrap (true); desc.add_css_class ("sg-secondary");
            box.append (h); box.append (desc);

            var grid = new Gtk.Grid ();
            grid.set_row_spacing (10); grid.set_column_spacing (12);
            var name_e = new Gtk.Entry ();
            /* TRANSLATORS: example full name shown as a placeholder for user.name. */
            name_e.set_placeholder_text (_("Ada Lovelace")); name_e.set_hexpand (true);
            vm.bind_property ("global-user-name", name_e, "text",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var email_e = new Gtk.Entry ();
            email_e.set_placeholder_text ("ada@example.com"); email_e.set_hexpand (true);
            vm.bind_property ("global-user-email", email_e, "text",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            grid.attach (new Gtk.Label (_("Name:")), 0, 0, 1, 1);
            grid.attach (name_e, 1, 0, 1, 1);
            grid.attach (new Gtk.Label (_("Email:")), 0, 1, 1, 1);
            grid.attach (email_e, 1, 1, 1, 1);
            box.append (grid);

            var save_chk = new Gtk.CheckButton.with_label (_("Save to global git config (~/.gitconfig)"));
            vm.bind_property ("save-global-identity", save_chk, "active",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            box.append (save_chk);
            return box;
        }

        /* The card for `style` is active exactly when the view model's style is `style`. */
        private static void bind_card (Gtk.Builder builder, string id, MainWindowStyle style, WelcomeWizardViewModel vm) {
            var card = builder.get_object (id) as Gtk.ToggleButton;
            if (card == null) {
                return;
            }
            card.set_active (vm.style == style);
            var vm_ref = new WeakObjectRef (vm);
            card.toggled.connect ((b) => {
                var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                if (v != null && b.get_active ()) {
                    v.style = style;
                }
            });
        }

        private static void continue_to_repository_selection (WelcomeWizardViewModel vm, Gtk.Window window) {
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            vm.finished.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                if (w == null) {
                    return;
                }
                // Revisit (Preferences → Run Setup Again…) only closes the wizard. On the first run the
                // normal start-up path follows: the last repository, or an empty main window.
                if (v == null || !v.revisit) {
                    var app = w.get_application ();
                    if (app != null) {
                        app.activate_action ("startup", null);
                    }
                }
                w.close ();
            });
        }
    }
}
