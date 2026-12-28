using NoGit.Core;
using NoGit.Git;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Repository Settings dialog (`repo_settings` in `dialogs_workflow.ui`) bound to
     * {@link RepoSettingsViewModel} for local Identity (`user.name`, `user.email`), the SSH command
     * (`core.sshCommand`) and Remotes.
     * Credential Helper and Tag-Grouping stay disabled sample placeholders for Stages 6 and 8.
     */
    public class RepoSettingsView : View {
        public RepoSettingsViewModel? view_model { get; private set; }

        private const string[] TAB_PAGE_NAMES = {
            "identity", "credential", "tag_group", "remotes", "lfs", "performance", "submodules", "worktrees"
        };
        private const string[] TAB_TITLES = {
            N_("Git Config"), N_("Credential Helper"), N_("Tag-Grouping"), N_("Remotes"), N_("Git LFS"), N_("Performance"), N_("Submodules"), N_("Worktrees")
        };

        protected override void configure () {
            if (context != null && context.session != null) {
                view_model = new RepoSettingsViewModel (context.session);
                if (!context.services.in_memory) {
                    view_model.load_lfs_info_async.begin ();
                }
                view_model.load_submodules_async.begin ();
            }
            configure_repo_settings (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        public void select_tab (string page_name) {
            var tabs = builder.get_object ("repo_settings_tabs_list") as Gtk.ListBox;
            if (tabs == null) {
                return;
            }
            for (int i = 0; i < TAB_PAGE_NAMES.length; i++) {
                if (TAB_PAGE_NAMES[i] == page_name) {
                    Widgets.select_row (tabs, i);
                    return;
                }
            }
        }

        /* Static on purpose: closures must not capture `this` (see View). */
        internal static void configure_repo_settings (
            Gtk.Builder builder,
            Gtk.Window window,
            RepoSettingsViewModel? vm = null
        ) {
            var tabs = builder.get_object ("repo_settings_tabs_list") as Gtk.ListBox;
            var stack = builder.get_object ("repo_settings_stack") as Gtk.Stack;
            var section_lbl = builder.get_object ("repo_settings_section_label") as Gtk.Label;
            if (tabs != null && stack != null) {
                var stack_ref = new WeakObjectRef (stack);
                var sec_ref = (section_lbl != null) ? new WeakObjectRef (section_lbl) : null;
                tabs.row_selected.connect ((row) => {
                    if (row == null) {
                        return;
                    }
                    int idx = row.get_index ();
                    var st = stack_ref.get_obj () as Gtk.Stack;
                    if (st != null && idx >= 0 && idx < TAB_PAGE_NAMES.length) {
                        st.set_visible_child_name (TAB_PAGE_NAMES[idx]);
                    }
                    var lbl = (sec_ref != null) ? (sec_ref.get_obj () as Gtk.Label) : null;
                    if (lbl != null && idx >= 0 && idx < TAB_TITLES.length) {
                        lbl.set_label (_ (TAB_TITLES[idx]));
                    }
                });
                Widgets.select_row (tabs, 0);
            }

            var win_ref = new WeakWindowRef (window);
            ViewHelpers.wire_close_button (builder, "repo_settings_cancel_btn", window);
            var ok_btn = builder.get_object ("repo_settings_ok_btn") as Gtk.Button;

            if (vm == null) {
                ViewHelpers.wire_close_button (builder, "repo_settings_ok_btn", window);
                bind_preview_remotes (builder);
                return;
            }

            var vm_ref = new WeakObjectRef (vm);

            vm.bind_property ("dialog-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
            var header_title = builder.get_object ("repo_settings_header_title") as Gtk.Label;
            if (header_title != null) {
                vm.bind_property ("dialog-title", header_title, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var path_lbl = builder.get_object ("repo_settings_path_label") as Gtk.Label;
            if (path_lbl != null) {
                vm.bind_property ("repo-path", path_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }

            bind_identity_tab (builder, vm);
            bind_credential_tab (builder, vm);
            bind_tag_group_tab (builder, vm);
            bind_remotes_tab (builder, win_ref, vm_ref, vm);
            bind_lfs_tab (builder, vm);
            bind_performance_tab (builder, vm);
            bind_submodules_tab (tabs, stack, win_ref, vm_ref, vm);
            bind_worktrees_tab (tabs, stack, vm);

            if (ok_btn != null) {
                vm.bind_property ("busy", ok_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.INVERT_BOOLEAN);
                ok_btn.clicked.connect (() => {
                    save_and_close.begin (vm_ref, win_ref);
                });
            }
        }

        private static void bind_credential_tab (Gtk.Builder builder, RepoSettingsViewModel vm) {
            var drop = builder.get_object ("repo_settings_cred_mode_dropdown") as Gtk.DropDown;
            var chk = builder.get_object ("repo_settings_cred_helper_toggle") as Gtk.CheckButton;
            var chain = builder.get_object ("repo_settings_cred_chain_label") as Gtk.Label;
            if (drop != null) {
                drop.set_selected ((uint) vm.credential_helper_mode);
                var vm_ref = new WeakObjectRef (vm);
                drop.notify["selected"].connect ((o, p) => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    var d = o as Gtk.DropDown;
                    if (v != null && d != null) {
                        v.credential_helper_mode = (int) d.get_selected ();
                    }
                });
            }
            if (chk != null) {
                chk.set_active (vm.credential_helper_mode == 1);
                var vm_ref = new WeakObjectRef (vm);
                var d_ref = (drop != null) ? new WeakObjectRef (drop) : null;
                chk.toggled.connect ((b) => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    var d = d_ref != null ? d_ref.get_obj () as Gtk.DropDown : null;
                    if (v != null) {
                        v.credential_helper_mode = b.get_active () ? 1 : 0;
                        if (d != null) d.set_selected ((uint) v.credential_helper_mode);
                    }
                });
            }
            if (chain != null) {
                vm.bind_property ("credential-chain-text", chain, "label", GLib.BindingFlags.SYNC_CREATE);
            }
        }

        private static void bind_tag_group_tab (Gtk.Builder builder, RepoSettingsViewModel vm) {
            var en = builder.get_object ("repo_settings_tag_group_enable") as Gtk.CheckButton;
            var rel = builder.get_object ("repo_settings_tag_release_pattern") as Gtk.Entry;
            var mil = builder.get_object ("repo_settings_tag_milestone_pattern") as Gtk.Entry;
            var fb = builder.get_object ("repo_settings_tag_fallback_entry") as Gtk.Entry;
            var prev = builder.get_object ("repo_settings_tag_preview_label") as Gtk.Label;
            if (en != null) {
                vm.bind_property ("tag-group-enabled", en, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (rel != null) {
                vm.bind_property ("tag-release-pattern", rel, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (mil != null) {
                vm.bind_property ("tag-milestone-pattern", mil, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (fb != null) {
                vm.bind_property ("tag-fallback", fb, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (prev != null) {
                vm.bind_property ("tag-preview-text", prev, "label", GLib.BindingFlags.SYNC_CREATE);
            }
        }

        private static void bind_lfs_tab (Gtk.Builder builder, RepoSettingsViewModel vm) {
            var lbl = builder.get_object ("repo_settings_lfs_status_label") as Gtk.Label;
            var list = builder.get_object ("repo_settings_lfs_list") as Gtk.ListBox;
            if (lbl != null) {
                vm.bind_property ("lfs-status-text", lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (list != null) {
                list.bind_model (vm.lfs_patterns, (item) => {
                    var lp = item as LfsPatternRow;
                    var row = new Gtk.ListBoxRow ();
                    if (lp != null) {
                        var l = new Gtk.Label (lp.rule);
                        l.set_xalign (0);
                        row.set_child (l);
                    }
                    return row;
                });
            }
        }

        private static void bind_preview_remotes (Gtk.Builder builder) {
            var list = builder.get_object ("repo_settings_remotes_list") as Gtk.ListBox;
            if (list != null) {
                Widgets.clear_listbox (list);
                list.append (make_remote_row_widget ("origin", "https://github.com/nogit-examples/features-odyssey.git"));
                Widgets.select_row (list, 0);
            }
        }

        private static void bind_identity_tab (Gtk.Builder builder, RepoSettingsViewModel vm) {
            var name_entry = builder.get_object ("repo_settings_user_name_entry") as Gtk.Entry;
            var email_entry = builder.get_object ("repo_settings_user_email_entry") as Gtk.Entry;
            var hint_lbl = builder.get_object ("repo_settings_identity_hint_label") as Gtk.Label;
            var err_lbl = builder.get_object ("repo_settings_identity_error_label") as Gtk.Label;

            if (name_entry != null) {
                vm.bind_property (
                    "user-name", name_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (email_entry != null) {
                vm.bind_property (
                    "user-email", email_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (hint_lbl != null) {
                vm.bind_property ("effective-identity-hint", hint_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (err_lbl != null) {
                bind_optional_error_label (err_lbl, vm, "identity-error");
            }

            // The identity and SSH rows sit in separate grids: one label width lines their fields up.
            var label_width = new Gtk.SizeGroup (Gtk.SizeGroupMode.HORIZONTAL);
            foreach (string id in new string[] {
                "repo_settings_user_name_label", "repo_settings_user_email_label", "repo_settings_ssh_command_label"
            }) {
                var lbl = builder.get_object (id) as Gtk.Widget;
                if (lbl != null) {
                    label_width.add_widget (lbl);
                }
            }

            var ssh_entry = builder.get_object ("repo_settings_ssh_command_entry") as Gtk.Entry;
            var ssh_hint_lbl = builder.get_object ("repo_settings_ssh_hint_label") as Gtk.Label;
            var ssh_err_lbl = builder.get_object ("repo_settings_ssh_error_label") as Gtk.Label;
            if (ssh_entry != null) {
                vm.bind_property (
                    "ssh-command", ssh_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (ssh_hint_lbl != null) {
                vm.bind_property ("effective-ssh-hint", ssh_hint_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (ssh_err_lbl != null) {
                bind_optional_error_label (ssh_err_lbl, vm, "ssh-command-error");
            }
        }

        private static void bind_remotes_tab (
            Gtk.Builder builder,
            WeakWindowRef win_ref,
            WeakObjectRef vm_ref,
            RepoSettingsViewModel vm
        ) {
            var list = builder.get_object ("repo_settings_remotes_list") as Gtk.ListBox;
            var add_btn = builder.get_object ("repo_settings_remote_add_btn") as Gtk.Button;
            var remove_btn = builder.get_object ("repo_settings_remote_remove_btn") as Gtk.Button;
            var form_title = builder.get_object ("repo_settings_remote_form_title") as Gtk.Label;
            var name_entry = builder.get_object ("repo_settings_remote_name_entry") as Gtk.Entry;
            var url_entry = builder.get_object ("repo_settings_remote_url_entry") as Gtk.Entry;
            var err_lbl = builder.get_object ("repo_settings_remote_error_label") as Gtk.Label;
            var cancel_btn = builder.get_object ("repo_settings_remote_cancel_btn") as Gtk.Button;
            var apply_btn = builder.get_object ("repo_settings_remote_apply_btn") as Gtk.Button;

            if (list != null) {
                list.bind_model (vm.remotes, create_remote_row);
                list.row_selected.connect ((row) => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v == null || row == null) {
                        return;
                    }
                    int idx = row.get_index ();
                    if (idx >= 0 && (uint) idx < v.remotes.get_n_items ()) {
                        v.remote_form_adding = false;
                        v.selected_remote = (RemoteConfigRow) v.remotes.get_item ((uint) idx);
                    }
                });
                var list_ref = new WeakObjectRef (list);
                vm.notify["selected-remote"].connect (() => {
                    sync_selected_remote_row (list_ref.get_obj () as Gtk.ListBox, vm_ref.get_obj () as RepoSettingsViewModel);
                });
                vm.remotes.items_changed.connect (() => {
                    sync_selected_remote_row (list_ref.get_obj () as Gtk.ListBox, vm_ref.get_obj () as RepoSettingsViewModel);
                });
                sync_selected_remote_row (list, vm);
            }

            if (name_entry != null) {
                vm.bind_property (
                    "remote-name-input", name_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (url_entry != null) {
                vm.bind_property (
                    "remote-url-input", url_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (add_btn != null) {
                vm.bind_property ("busy", add_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.INVERT_BOOLEAN);
                var name_ref = (name_entry != null) ? new WeakObjectRef (name_entry) : null;
                add_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        v.begin_add_remote ();
                    }
                    var ne = (name_ref != null) ? (name_ref.get_obj () as Gtk.Entry) : null;
                    if (ne != null) {
                        ne.grab_focus ();
                    }
                });
            }
            if (remove_btn != null) {
                vm.bind_property ("can-remove-remote", remove_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                remove_btn.clicked.connect (() => {
                    confirm_and_remove_remote.begin (win_ref, vm_ref);
                });
            }
            if (cancel_btn != null) {
                vm.bind_property ("remote-form-adding", cancel_btn, "visible", GLib.BindingFlags.SYNC_CREATE);
                cancel_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        v.cancel_add_remote ();
                    }
                });
            }
            if (apply_btn != null) {
                vm.bind_property ("can-apply-remote", apply_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("remote-form-adding", apply_btn, "label", GLib.BindingFlags.SYNC_CREATE, (b, src, ref dst) => {
                    dst.set_string (src.get_boolean () ? _("Add Remote") : _("Save Remote"));
                    return true;
                });
                apply_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        v.apply_remote_form.begin ();
                    }
                });
            }
            if (form_title != null) {
                vm.bind_property ("remote-form-adding", form_title, "label", GLib.BindingFlags.SYNC_CREATE, (b, src, ref dst) => {
                    dst.set_string (src.get_boolean () ? _("Add New Remote") : _("Selected Remote"));
                    return true;
                });
            }
            if (err_lbl != null) {
                var err_ref = new WeakObjectRef (err_lbl);
                vm.notify["remote-error"].connect (() => {
                    sync_remote_error_label (err_ref.get_obj () as Gtk.Label, vm_ref.get_obj () as RepoSettingsViewModel);
                });
                vm.notify["remote-validation-error"].connect (() => {
                    sync_remote_error_label (err_ref.get_obj () as Gtk.Label, vm_ref.get_obj () as RepoSettingsViewModel);
                });
                sync_remote_error_label (err_lbl, vm);
            }
        }

        private static void sync_remote_error_label (Gtk.Label? lbl, RepoSettingsViewModel? v) {
            if (lbl == null || v == null) {
                return;
            }
            string? msg = v.remote_error ?? v.remote_validation_error;
            lbl.set_text (msg ?? "");
            lbl.set_visible (msg != null && msg != "");
        }

        private static void bind_optional_error_label (Gtk.Label lbl, RepoSettingsViewModel vm, string prop) {
            vm.bind_property (prop, lbl, "label", GLib.BindingFlags.SYNC_CREATE, (b, src, ref dst) => {
                unowned string? t = src.get_string ();
                dst.set_string (t ?? "");
                return true;
            });
            vm.bind_property (prop, lbl, "visible", GLib.BindingFlags.SYNC_CREATE, (b, src, ref dst) => {
                unowned string? t = src.get_string ();
                dst.set_boolean (t != null && t != "");
                return true;
            });
        }

        private static void sync_selected_remote_row (Gtk.ListBox? list, RepoSettingsViewModel? vm) {
            if (list == null || vm == null || vm.selected_remote == null) {
                return;
            }
            uint pos = 0;
            if (vm.remotes.find (vm.selected_remote, out pos)) {
                Widgets.select_row (list, (int) pos);
            }
        }

        private static Gtk.Widget create_remote_row (GLib.Object obj) {
            var r = (RemoteConfigRow) obj;
            return make_remote_row_widget (r.name, r.url);
        }

        private static Gtk.Widget make_remote_row_widget (string name, string url) {
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            box.set_margin_top (6);
            box.set_margin_bottom (6);
            box.set_margin_start (8);
            box.set_margin_end (8);
            box.append (Widgets.make_pill (name, "sg-pill-remote"));
            box.append (Widgets.make_label (url, "sg-muted", 0.0f, true, Pango.EllipsizeMode.END));
            row.set_child (box);
            return row;
        }

        private static async void confirm_and_remove_remote (WeakWindowRef win_ref, WeakObjectRef vm_ref) {
            var w = win_ref.get_window ();
            var v = vm_ref.get_obj () as RepoSettingsViewModel;
            if (w == null || v == null || v.selected_remote == null) {
                return;
            }
            string name = v.selected_remote.name;
            bool ok = yield Confirm.ask (
                w,
                _("Remove Remote '%s'?").printf (name),
                _("Remove remote '%s' and all its remote-tracking branches from local configuration?\n\nLocal branches currently tracking '%s' will lose their upstream configuration.").printf (name, name),
                _("Remove"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            v = vm_ref.get_obj () as RepoSettingsViewModel;
            if (v != null) {
                yield v.remove_remote (name);
            }
        }

        private static async void save_and_close (WeakObjectRef vm_ref, WeakWindowRef win_ref) {
            var v = vm_ref.get_obj () as RepoSettingsViewModel;
            if (v == null) {
                return;
            }
            if (v.has_unsaved_remote_edits ()) {
                var w_prompt = win_ref.get_window ();
                if (w_prompt == null) {
                    return;
                }
                if (v.can_apply_remote) {
                    int choice = yield Confirm.choose (
                        w_prompt,
                        _("Unapplied Remote Edits"),
                        _("The Remotes form has unapplied changes (%s).\n\nApply them before saving identity settings and closing?").printf (
                            v.remote_name_input.strip ()
                        ),
                        { _("Apply & Close"), _("Discard Remote Edits"), _("Cancel") },
                        0,
                        2
                    );
                    if (choice == 2) {
                        return;
                    }
                    v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v == null) {
                        return;
                    }
                    if (choice == 0 && !(yield v.apply_remote_form ())) {
                        return;
                    }
                } else {
                    string detail = v.remote_validation_error ?? _("Remote name and URL must both be filled in.");
                    int choice = yield Confirm.choose (
                        w_prompt,
                        _("Unapplied Remote Edits"),
                        _("The Remotes form has incomplete or invalid changes (%s).\n\nDiscard remote edits and continue?").printf (detail),
                        { _("Discard Remote Edits"), _("Cancel") },
                        1,
                        1
                    );
                    if (choice == 1) {
                        return;
                    }
                    v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v == null) {
                        return;
                    }
                }
            }
            if (!(yield v.save_all_async ())) {
                return;
            }
            var w = win_ref.get_window ();
            if (w != null) {
                w.close ();
            }
        }

        private static void bind_performance_tab (Gtk.Builder builder, RepoSettingsViewModel vm) {
            var status_lbl = builder.get_object ("repo_settings_cg_status_label") as Gtk.Label;
            if (status_lbl != null) {
                vm.bind_property ("commit-graph-status-text", status_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var msg_lbl = builder.get_object ("repo_settings_perf_msg_label") as Gtk.Label;
            if (msg_lbl != null) {
                var msg_ref = new WeakObjectRef (msg_lbl);
                var vm_ref = new WeakObjectRef (vm);
                vm.notify["performance-message"].connect (() => {
                    var l = msg_ref.get_obj () as Gtk.Label;
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (l != null && v != null) {
                        l.set_text (v.performance_message ?? "");
                        l.set_visible (v.performance_message != null && v.performance_message != "");
                    }
                });
            }
            var vm_ref = new WeakObjectRef (vm);
            var cg_btn = builder.get_object ("repo_settings_cg_write_btn") as Gtk.Button;
            if (cg_btn != null) {
                vm.bind_property ("busy", cg_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.INVERT_BOOLEAN);
                cg_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        v.write_commit_graph_async.begin ();
                    }
                });
            }
            var maint_btn = builder.get_object ("repo_settings_maint_start_btn") as Gtk.Button;
            if (maint_btn != null) {
                vm.bind_property ("busy", maint_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.INVERT_BOOLEAN);
                maint_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        v.start_maintenance_async.begin ();
                    }
                });
            }
            var uc_lbl = builder.get_object ("repo_settings_uc_status_label") as Gtk.Label;
            if (uc_lbl != null) {
                vm.bind_property ("untracked-cache-status-text", uc_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var uc_chk = builder.get_object ("repo_settings_untracked_cache_check") as Gtk.CheckButton;
            if (uc_chk != null) {
                vm.bind_property ("busy", uc_chk, "sensitive", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.INVERT_BOOLEAN);
                var uc_ref = new WeakObjectRef (uc_chk);
                bool syncing_uc = true;
                uc_chk.set_active (vm.untracked_cache_enabled);
                syncing_uc = false;
                vm.notify["untracked-cache-enabled"].connect (() => {
                    var c = uc_ref.get_obj () as Gtk.CheckButton;
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (c != null && v != null && c.get_active () != v.untracked_cache_enabled) {
                        syncing_uc = true;
                        c.set_active (v.untracked_cache_enabled);
                        syncing_uc = false;
                    }
                });
                uc_chk.toggled.connect ((c) => {
                    if (syncing_uc) {
                        return;
                    }
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null && c.get_active () != v.untracked_cache_enabled) {
                        v.set_untracked_cache_async.begin (c.get_active ());
                    }
                });
            }
            var fsm_chk = builder.get_object ("repo_settings_fsmonitor_check") as Gtk.CheckButton;
            if (fsm_chk != null) {
                vm.bind_property ("busy", fsm_chk, "sensitive", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.INVERT_BOOLEAN);
                var fsm_ref = new WeakObjectRef (fsm_chk);
                bool syncing_fsm = true;
                fsm_chk.set_active (vm.fsmonitor_enabled);
                syncing_fsm = false;
                vm.notify["fsmonitor-enabled"].connect (() => {
                    var c = fsm_ref.get_obj () as Gtk.CheckButton;
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (c != null && v != null && c.get_active () != v.fsmonitor_enabled) {
                        syncing_fsm = true;
                        c.set_active (v.fsmonitor_enabled);
                        syncing_fsm = false;
                    }
                });
                fsm_chk.toggled.connect ((c) => {
                    if (syncing_fsm) {
                        return;
                    }
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null && c.get_active () != v.fsmonitor_enabled) {
                        v.set_fsmonitor_async.begin (c.get_active ());
                    }
                });
            }
        }

        /* Worktrees: the untracked files new worktrees copy (D3) and their default color. */
        private static void bind_worktrees_tab (Gtk.ListBox? tabs, Gtk.Stack? stack, RepoSettingsViewModel vm) {
            if (tabs == null || stack == null) {
                return;
            }
            var tab_row = new Gtk.ListBoxRow ();
            var tab_lbl = Widgets.make_label (_("Worktrees"));
            tab_lbl.set_margin_start (10);
            tab_lbl.set_margin_end (10);
            tab_lbl.set_margin_top (6);
            tab_lbl.set_margin_bottom (6);
            tab_row.set_child (tab_lbl);
            tabs.append (tab_row);

            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            page.set_margin_top (12);
            page.set_margin_bottom (12);
            page.set_margin_start (12);
            page.set_margin_end (12);

            page.append (Widgets.make_label (_("Copy into New Worktrees"), "heading", 0.0f));
            page.append (Widgets.make_label (
                _("Untracked files that git does not check out, such as .env. One pattern per line; a trailing / copies a folder."),
                "sg-muted", 0.0f, false, null, true));
            var view = new Gtk.TextView ();
            view.set_monospace (true);
            view.set_wrap_mode (Gtk.WrapMode.NONE);
            view.set_top_margin (6);
            view.set_bottom_margin (6);
            view.set_left_margin (6);
            view.set_right_margin (6);
            AccessibilityHelper.set_accessible_label (view, _("Copy into New Worktrees"));
            vm.bind_property ("worktree-copy-files", view.buffer, "text",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var sw = new Gtk.ScrolledWindow ();
            sw.set_min_content_height (120);
            sw.set_vexpand (true);
            sw.set_has_frame (true);
            sw.set_child (view);
            page.append (sw);

            var color_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            color_row.set_margin_top (6);
            var color_lbl = Widgets.make_label (_("Color for New Worktrees:"), null, 0.0f);
            color_row.append (color_lbl);
            string[] names = { _("Auto (First Unused)") };
            foreach (unowned string c in NoGit.Services.WorktreeColors.PALETTE) {
                names += WorktreesPanel.color_label (c);
            }
            var drop = new Gtk.DropDown (new Gtk.StringList (names), null);
            AccessibilityHelper.set_accessible_label (drop, _("Color for New Worktrees"));
            vm.bind_property ("worktree-default-color-index", drop, "selected",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            color_row.append (drop);
            page.append (color_row);

            stack.add_named (page, "worktrees");
        }

        private static void bind_submodules_tab (
            Gtk.ListBox? tabs,
            Gtk.Stack? stack,
            WeakWindowRef win_ref,
            WeakObjectRef vm_ref,
            RepoSettingsViewModel vm
        ) {
            if (tabs == null || stack == null) {
                return;
            }
            var tab_row = new Gtk.ListBoxRow ();
            var tab_lbl = Widgets.make_label (_("Submodules"));
            tab_lbl.set_margin_start (10);
            tab_lbl.set_margin_end (10);
            tab_lbl.set_margin_top (6);
            tab_lbl.set_margin_bottom (6);
            tab_row.set_child (tab_lbl);
            tabs.append (tab_row);

            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
            page.set_margin_top (12);
            page.set_margin_bottom (12);
            page.set_margin_start (12);
            page.set_margin_end (12);

            var toolbar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var add_sub_btn = new Gtk.Button.with_label (_("Add Submodule…"));
            add_sub_btn.set_tooltip_text (_("Clone and register a new submodule"));
            add_sub_btn.clicked.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as RepoSettingsViewModel;
                if (w != null) {
                    var add_win = View.open_from (w, "add_submodule_dialog", true);
                    if (add_win != null && v != null) {
                        var vv_ref = new WeakObjectRef (v);
                        add_win.close_request.connect (() => {
                            var rv = vv_ref.get_obj () as RepoSettingsViewModel;
                            if (rv != null) {
                                rv.load_submodules_async.begin ();
                            }
                            return false;
                        });
                    }
                }
            });
            toolbar.append (add_sub_btn);

            var init_all_btn = new Gtk.Button.with_label (_("Initialise All"));
            init_all_btn.set_tooltip_text (_("Initialise and update all submodules (`git submodule update --init --recursive`)"));
            init_all_btn.clicked.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as RepoSettingsViewModel;
                if (v != null) {
                    var view = w != null ? View.for_window (w) : null;
                    var srv = view != null && view.context != null ? view.context.services : null;
                    var req = new SubmoduleUpdateRequest () {
                        init = true,
                        recursive = true,
                        mode = SubmoduleUpdateMode.RECORDED
                    };
                    SubmoduleActions.update_with_guard.begin (w, srv, v.session, req, (o, r) => {
                        if (SubmoduleActions.update_with_guard.end (r)) {
                            v.load_submodules_async.begin ();
                        }
                    });
                }
            });
            toolbar.append (init_all_btn);

            var sync_all_btn = new Gtk.Button.with_label (_("Sync URLs"));
            sync_all_btn.set_tooltip_text (_("Copy URLs from .gitmodules into .git/config (`git submodule sync`)"));
            sync_all_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as RepoSettingsViewModel;
                if (v != null) v.submodule_sync_async.begin ();
            });
            toolbar.append (sync_all_btn);
            page.append (toolbar);

            var list = new Gtk.ListBox ();
            list.set_selection_mode (Gtk.SelectionMode.NONE);
            list.add_css_class ("boxed-list");
            list.bind_model (vm.submodules, (obj) => {
                var row_vm = (SubmoduleConfigRow) obj;
                var r = new Gtk.ListBoxRow ();
                var vbox = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
                vbox.set_margin_top (8);
                vbox.set_margin_bottom (8);
                vbox.set_margin_start (10);
                vbox.set_margin_end (10);

                var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                string title_str = (row_vm.name != "" && row_vm.name != row_vm.path)
                    ? "%s (%s)".printf (row_vm.name, row_vm.path)
                    : row_vm.path;
                header.append (Widgets.make_label (title_str, "heading", 0.0f, true, Pango.EllipsizeMode.END));
                header.append (Widgets.make_pill (row_vm.state_label, "sg-muted"));
                if (row_vm.url_out_of_sync) {
                    header.append (Widgets.make_pill (_("URLs out of sync"), "sg-badge-behind"));
                }
                vbox.append (header);

                string sm_path = row_vm.path;
                var url_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var url_entry = new Gtk.Entry ();
                url_entry.set_text (row_vm.url);
                url_entry.set_placeholder_text (_(".gitmodules URL"));
                url_entry.set_hexpand (true);
                url_row.append (url_entry);
                var save_url_btn = new Gtk.Button.with_label (_("Set URL"));
                save_url_btn.set_tooltip_text (_("Update submodule URL in .gitmodules and sync"));
                save_url_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        v.submodule_set_url_async.begin (sm_path, url_entry.get_text ().strip ());
                    }
                });
                url_row.append (save_url_btn);
                vbox.append (url_row);

                if (row_vm.url_out_of_sync) {
                    var active_lbl = Widgets.make_label (
                        _("Active URL (.git/config): %s").printf (row_vm.active_url),
                        "sg-muted", 0.0f, true, Pango.EllipsizeMode.END
                    );
                    vbox.append (active_lbl);
                }

                var br_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var br_entry = new Gtk.Entry ();
                br_entry.set_text (row_vm.branch);
                br_entry.set_placeholder_text (_("Tracked branch (leave blank for pinned commit)"));
                br_entry.set_hexpand (true);
                br_row.append (br_entry);
                var save_br_btn = new Gtk.Button.with_label (_("Set Branch"));
                save_br_btn.set_tooltip_text (_("Set or clear `branch` in .gitmodules"));
                save_br_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        v.submodule_set_branch_async.begin (sm_path, br_entry.get_text ().strip ());
                    }
                });
                br_row.append (save_br_btn);
                vbox.append (br_row);

                var act_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var upd_btn = new Gtk.Button.with_label (_("Update"));
                upd_btn.set_tooltip_text (_("Check out the commit recorded by the parent"));
                upd_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        var view = w != null ? View.for_window (w) : null;
                        var srv = view != null && view.context != null ? view.context.services : null;
                        var req = new SubmoduleUpdateRequest () {
                            paths = { sm_path },
                            init = true,
                            recursive = true,
                            mode = SubmoduleUpdateMode.RECORDED
                        };
                        SubmoduleActions.update_with_guard.begin (w, srv, v.session, req, (o, res) => {
                            if (SubmoduleActions.update_with_guard.end (res)) {
                                v.load_submodules_async.begin ();
                            }
                        });
                    }
                });
                act_row.append (upd_btn);

                var rem_upd_btn = new Gtk.Button.with_label (_("Update Remote"));
                rem_upd_btn.set_tooltip_text (_("Fetch and update submodule to its tracked remote branch (`--remote`)"));
                rem_upd_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        var view = w != null ? View.for_window (w) : null;
                        var srv = view != null && view.context != null ? view.context.services : null;
                        var req = new SubmoduleUpdateRequest () {
                            paths = { sm_path },
                            init = true,
                            recursive = true,
                            mode = SubmoduleUpdateMode.REMOTE_CHECKOUT
                        };
                        SubmoduleActions.update_with_guard.begin (w, srv, v.session, req, (o, res) => {
                            if (SubmoduleActions.update_with_guard.end (res)) {
                                v.load_submodules_async.begin ();
                            }
                        });
                    }
                });
                act_row.append (rem_upd_btn);

                if (row_vm.has_embedded_git_dir) {
                    var absorb_btn = new Gtk.Button.with_label (_("Absorb .git…"));
                    absorb_btn.set_tooltip_text (_("Move embedded .git directory into parent .git/modules/"));
                    absorb_btn.clicked.connect (() => {
                        var v = vm_ref.get_obj () as RepoSettingsViewModel;
                        if (v != null) v.submodule_absorb_async.begin (sm_path);
                    });
                    act_row.append (absorb_btn);
                }

                var spacer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                spacer.set_hexpand (true);
                act_row.append (spacer);

                var rm_btn = new Gtk.Button.with_label (_("Remove…"));
                rm_btn.set_tooltip_text (_("Deinitialise and remove this submodule"));
                rm_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as RepoSettingsViewModel;
                    if (v != null) {
                        var view = w != null ? View.for_window (w) : null;
                        var srv = view != null && view.context != null ? view.context.services : null;
                        SubmoduleActions.remove_two_step.begin (w, srv, v.session, sm_path, (o, res) => {
                            if (SubmoduleActions.remove_two_step.end (res)) {
                                v.load_submodules_async.begin ();
                            }
                        });
                    }
                });
                act_row.append (rm_btn);
                vbox.append (act_row);

                r.set_child (vbox);
                return r;
            });
            var sc = new Gtk.ScrolledWindow ();
            sc.set_vexpand (true);
            sc.set_child (list);
            page.append (sc);

            var gitdir_note = Widgets.make_label (
                _("Git stores submodule repositories under .git/modules/ in the parent so switching branches doesn't lose them."),
                "sg-muted", 0.0f, true
            );
            gitdir_note.set_wrap (true);
            page.append (gitdir_note);

            var msg_lbl = Widgets.make_label ("", "sg-secondary", 0.0f, true);
            vm.bind_property ("submodule-message", msg_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            page.append (msg_lbl);

            stack.add_named (page, "submodules");
        }
    }
}
