using NoGit.Core;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Repository Settings dialog (`repo_settings` in `dialogs_workflow.ui`) bound to
     * {@link RepoSettingsViewModel} for local Identity (`user.name`, `user.email`) and Remotes.
     * Credential Helper and Tag-Grouping stay disabled sample placeholders for Stages 6 and 8.
     */
    public class RepoSettingsView : View {
        public RepoSettingsViewModel? view_model { get; private set; }

        private const string[] TAB_PAGE_NAMES = {
            "identity", "credential", "tag_group", "remotes", "lfs"
        };
        private const string[] TAB_TITLES = {
            "Git Config", "Credential Helper", "Tag-Grouping", "Remotes", "Git LFS"
        };

        protected override void configure () {
            if (context != null && context.session != null) {
                view_model = new RepoSettingsViewModel (context.session);
                if (!context.demo) {
                    view_model.load_lfs_info_async.begin ();
                }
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
                        lbl.set_label (TAB_TITLES[idx]);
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
                    dst.set_string (src.get_boolean () ? "Add Remote" : "Save Remote");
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
                    dst.set_string (src.get_boolean () ? "Add New Remote" : "Selected Remote");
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
                "Remove Remote '%s'?".printf (name),
                "Remove remote '%s' and all its remote-tracking branches from local configuration?\n\nLocal branches currently tracking '%s' will lose their upstream configuration.".printf (name, name),
                "Remove",
                "Cancel"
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
                        "Unapplied Remote Edits",
                        "The Remotes form has unapplied changes (%s).\n\nApply them before saving identity settings and closing?".printf (
                            v.remote_name_input.strip ()
                        ),
                        { "Apply & Close", "Discard Remote Edits", "Cancel" },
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
                    string detail = v.remote_validation_error ?? "Remote name and URL must both be filled in.";
                    int choice = yield Confirm.choose (
                        w_prompt,
                        "Unapplied Remote Edits",
                        "The Remotes form has incomplete or invalid changes (%s).\n\nDiscard remote edits and continue?".printf (detail),
                        { "Discard Remote Edits", "Cancel" },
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
    }
}
