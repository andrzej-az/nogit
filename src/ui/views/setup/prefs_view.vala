using NoGit.Core;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /** Preferences window bound cleanly to {@link PrefsViewModel}. */
    public class PrefsView : View {
        public PrefsViewModel? view_model { get; private set; }
        private GLib.Cancellable? load_cancellable = null;

        protected override void configure () {
            if (context != null && context.services != null) {
                view_model = new PrefsViewModel (context.services);
                if (!context.services.in_memory) {
                    load_cancellable = new GLib.Cancellable ();
                    view_model.load_external_state_async.begin (load_cancellable);
                }
            }
            configure_prefs_window (builder, window, view_model);
        }

        protected override void cleanup () {
            if (load_cancellable != null) {
                load_cancellable.cancel ();
                load_cancellable = null;
            }
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        internal static void configure_prefs_window (
            Gtk.Builder builder,
            Gtk.Window window,
            PrefsViewModel? vm = null
        ) {
            var footer = builder.get_object ("prefs_footer_label") as Gtk.Label;
            if (footer != null) {
                footer.set_label (_("Stored in GSettings (dev.nogit.NoGit)"));
            }
            if (vm == null) {
                Widgets.select_row (builder.get_object ("prefs_category_list") as Gtk.ListBox, 5);
                ViewHelpers.wire_close_button (builder, "prefs_cancel_btn", window);
                ViewHelpers.wire_close_button (builder, "prefs_ok_btn", window);
                return;
            }

            var cat_list = builder.get_object ("prefs_category_list") as Gtk.ListBox;
            var count_lbl = builder.get_object ("prefs_categories_count_label") as Gtk.Label;
            var search = builder.get_object ("prefs_search_entry") as Gtk.SearchEntry;
            var stack = builder.get_object ("prefs_page_stack") as Gtk.Stack;
            var title_lbl = builder.get_object ("prefs_page_title_label") as Gtk.Label;
            var sub_lbl = builder.get_object ("prefs_page_subtitle_label") as Gtk.Label;

            if (stack != null) {
                stack.add_named (wrap_scroll (build_editors_page (vm)), "editors");
                stack.add_named (wrap_scroll (build_commands_page (window, vm)), "commands");
                stack.add_named (wrap_scroll (build_git_exe_page (window, vm)), "git_exe");
                stack.add_named (wrap_scroll (build_git_config_page (vm)), "git_config");
                stack.add_named (wrap_scroll (build_auth_page (vm)), "auth");
                stack.add_named (wrap_scroll (build_ai_page (window, vm)), "ai");
                stack.add_named (wrap_scroll (build_privacy_page (window, vm)), "privacy");
                stack.add_named (wrap_scroll (build_low_level_page (vm)), "low_level");
            }

            bind_ui_page_controls (builder, vm);

            var vm_ref = new WeakObjectRef (vm);
            var st_ref = new WeakObjectRef (stack);
            var t_ref = new WeakObjectRef (title_lbl);
            var s_ref = new WeakObjectRef (sub_lbl);
            var cnt_ref = new WeakObjectRef (count_lbl);
            var list_ref = new WeakObjectRef (cat_list);

            if (cat_list != null) {
                cat_list.bind_model (vm.categories, (item) => {
                    var c = item as PrefCategoryItem;
                    var row = new Gtk.ListBoxRow ();
                    if (c == null) {
                        return row;
                    }
                    var h = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                    var lbl = new Gtk.Label (c.title);
                    lbl.set_xalign (0); lbl.set_hexpand (true);
                    lbl.set_ellipsize (Pango.EllipsizeMode.END);
                    h.append (lbl);
                    if (c.badge != null) {
                        var b = new Gtk.Label (c.badge);
                        b.add_css_class ("sg-muted");
                        h.append (b);
                    }
                    row.set_child (h);
                    return row;
                });
                cat_list.row_selected.connect ((row) => {
                    var v = vm_ref.get_obj () as PrefsViewModel;
                    if (v != null && row != null) {
                        int idx = row.get_index ();
                        if (idx >= 0 && (uint) idx < v.categories.get_n_items ()) {
                            v.selected_category = v.categories.get_item ((uint) idx) as PrefCategoryItem;
                        }
                    }
                });
                vm.categories.items_changed.connect ((pos, rem, add) => {
                    var l = cnt_ref.get_obj () as Gtk.Label;
                    var v = vm_ref.get_obj () as PrefsViewModel;
                    if (l != null && v != null) {
                        l.set_label ("%u".printf (v.categories.get_n_items ()));
                    }
                });
                if (count_lbl != null) {
                    count_lbl.set_label ("%u".printf (vm.categories.get_n_items ()));
                }
            }

            vm.notify["selected-category"].connect (() => {
                sync_selected_category (
                    vm_ref.get_obj () as PrefsViewModel,
                    st_ref.get_obj () as Gtk.Stack,
                    t_ref.get_obj () as Gtk.Label,
                    s_ref.get_obj () as Gtk.Label,
                    list_ref.get_obj () as Gtk.ListBox
                );
            });
            sync_selected_category (vm, stack, title_lbl, sub_lbl, cat_list);

            if (search != null) {
                vm.bind_property ("search-query", search, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }

            var err_lbl = builder.get_object ("prefs_error_label") as Gtk.Label;
            if (err_lbl != null) {
                var e_ref = new WeakObjectRef (err_lbl);
                vm.notify["validation-error"].connect (() => {
                    var l = e_ref.get_obj () as Gtk.Label;
                    var v = vm_ref.get_obj () as PrefsViewModel;
                    if (l != null && v != null) {
                        bool show = v.validation_error != null && v.validation_error != "";
                        l.set_label (show ? v.validation_error : "");
                        l.set_visible (show);
                    }
                });
            }

            var cancel_btn = builder.get_object ("prefs_cancel_btn") as Gtk.Button;
            var ok_btn = builder.get_object ("prefs_ok_btn") as Gtk.Button;
            var win_ref = new WeakWindowRef (window);
            if (cancel_btn != null) {
                cancel_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as PrefsViewModel;
                    var w = win_ref.get_window ();
                    if (v != null) {
                        v.discard ();
                    }
                    if (w != null) {
                        w.close ();
                    }
                });
            }
            if (ok_btn != null) {
                vm.bind_property ("can-apply", ok_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                ok_btn.clicked.connect (() => {
                    apply_and_close.begin (vm_ref.get_obj () as PrefsViewModel, win_ref.get_window ());
                });
            }
        }

        private static async void apply_and_close (PrefsViewModel? vm, Gtk.Window? win) {
            if (vm == null) {
                return;
            }
            bool ok = yield vm.apply_async ();
            if (ok && win != null) {
                win.close ();
            }
        }

        private static void sync_selected_category (
            PrefsViewModel? vm,
            Gtk.Stack? stack,
            Gtk.Label? title_lbl,
            Gtk.Label? sub_lbl,
            Gtk.ListBox? cat_list
        ) {
            if (vm == null || vm.selected_category == null) {
                return;
            }
            var cat = vm.selected_category;
            if (stack != null && stack.get_child_by_name (cat.id) != null) {
                stack.set_visible_child_name (cat.id);
            }
            if (title_lbl != null) title_lbl.set_label (cat.title);
            if (sub_lbl != null) sub_lbl.set_label (cat.subtitle);
            if (cat_list != null) {
                for (uint i = 0; i < vm.categories.get_n_items (); i++) {
                    if (vm.categories.get_item (i) == cat) {
                        var row = cat_list.get_row_at_index ((int) i);
                        if (row != null && cat_list.get_selected_row () != row) {
                            cat_list.select_row (row);
                        }
                        break;
                    }
                }
            }
        }

        private static void bind_ui_page_controls (Gtk.Builder b, PrefsViewModel vm) {
            var grid = b.get_object ("prefs_appearance_grid") as Gtk.Grid;
            if (grid != null) {
                attach_font_row (grid, 3, vm, _("Interface font:"),
                    _("Used for menus, lists, dialogs and the commit graph"),
                    "interface-font-family", "interface-font-size", Theme.builtin_family (false), false);
                attach_font_row (grid, 4, vm, _("Code font:"),
                    _("Used for diffs, file contents, blame, compare and the conflict solver"),
                    "code-font-family", "code-font-size", Theme.builtin_family (true), true);
                attach_line_spacing_row (grid, 5, vm);
            }
            var main_window = b.get_object ("prefs_main_window_dropdown") as Gtk.DropDown;
            if (main_window != null) {
                vm.bind_property ("main-window-index", main_window, "selected",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            var theme = b.get_object ("prefs_theme_dropdown") as Gtk.DropDown;
            if (theme != null) {
                vm.bind_property ("theme-index", theme, "selected",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            var setup_btn = b.get_object ("prefs_run_setup_btn") as Gtk.Button;
            if (setup_btn != null) {
                var vm_ref_setup = new WeakObjectRef (vm);
                setup_btn.clicked.connect (() => {
                    var v = vm_ref_setup.get_obj () as PrefsViewModel;
                    if (v != null) {
                        run_setup_again.begin (setup_btn.get_root () as Gtk.Window, v);
                    }
                });
            }
            bind_radio_group (vm, "dblclick-index", new Gtk.CheckButton?[] {
                b.get_object ("prefs_dblclick_changes_radio") as Gtk.CheckButton,
                b.get_object ("prefs_dblclick_open_radio") as Gtk.CheckButton,
                b.get_object ("prefs_dblclick_stage_radio") as Gtk.CheckButton
            });
            bind_radio_group (vm, "filename-match-index", new Gtk.CheckButton?[] {
                b.get_object ("prefs_match_case_insensitive_radio") as Gtk.CheckButton,
                b.get_object ("prefs_match_case_sensitive_radio") as Gtk.CheckButton,
                b.get_object ("prefs_match_smart_radio") as Gtk.CheckButton
            });
            var df = b.get_object ("prefs_date_format_dropdown") as Gtk.DropDown;
            if (df != null) {
                vm.bind_property ("date-format-index", df, "selected",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            var tf = b.get_object ("prefs_time_format_dropdown") as Gtk.DropDown;
            if (tf != null) {
                vm.bind_property ("time-format-index", tf, "selected",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            var d_ex = b.get_object ("prefs_date_example_label") as Gtk.Label;
            if (d_ex != null) {
                vm.bind_property ("live-datetime-preview", d_ex, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var restore_btn = b.get_object ("prefs_restore_confirm_btn") as Gtk.Button;
            if (restore_btn != null) {
                var vm_ref = new WeakObjectRef (vm);
                restore_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as PrefsViewModel;
                    if (v != null) {
                        v.request_restore_confirmations ();
                    }
                });
            }
        }

        /*
         * Run Setup Again…: Preferences' unapplied draft is discarded (after asking when there is
         * one), Preferences closes, and the wizard opens. Otherwise Preferences' later Apply would
         * write its old values back over the wizard's choices.
         */
        private static async void run_setup_again (Gtk.Window? win, PrefsViewModel vm) {
            if (vm.has_unapplied_changes ()) {
                bool ok = yield Confirm.ask (win,
                    _("Discard Unapplied Changes?"),
                    _("Preferences has changes that have not been applied. They are discarded before the setup wizard opens."),
                    _("Discard and Run Setup"), _("Cancel"));
                if (!ok) {
                    return;
                }
            }
            vm.discard ();
            var app = (win != null) ? win.get_application () : null;
            if (win != null) {
                win.close ();
            }
            if (app != null) {
                app.activate_action ("setup", null);
            }
        }

        private delegate void FontRowSync ();

        /*
         * One font row: a family picker (showing the built-in family while the draft is ""),
         * a size in pixels and a reset button. Changes go to the draft and apply on OK.
         */
        private static void attach_font_row (Gtk.Grid grid, int row, PrefsViewModel vm,
                                             string label, string tooltip,
                                             string family_prop, string size_prop,
                                             string default_family, bool monospace_only) {
            var lbl = field_lbl (label);
            lbl.set_tooltip_text (tooltip);

            var dialog = new Gtk.FontDialog ();
            dialog.set_title (monospace_only ? _("Choose Code Font") : _("Choose Interface Font"));
            if (monospace_only) {
                dialog.set_filter (new Gtk.CustomFilter ((item) => {
                    var family = item as Pango.FontFamily;
                    if (family == null && item is Pango.FontFace) {
                        family = ((Pango.FontFace) item).get_family ();
                    }
                    return family == null || family.is_monospace ();
                }));
            }
            var font_btn = new Gtk.FontDialogButton (dialog);
            font_btn.set_level (Gtk.FontLevel.FAMILY);
            font_btn.set_use_font (true);
            font_btn.set_hexpand (true);
            font_btn.set_size_request (160, -1);
            font_btn.set_tooltip_text (tooltip);
            font_btn.update_property (Gtk.AccessibleProperty.LABEL, label.replace (":", ""), -1);

            var size_spin = new Gtk.SpinButton.with_range (
                SettingsService.MIN_FONT_SIZE, SettingsService.MAX_FONT_SIZE, 1);
            size_spin.set_tooltip_text (_("Font size in pixels"));
            size_spin.update_property (Gtk.AccessibleProperty.LABEL, _("Font size in pixels"), -1);
            vm.bind_property (size_prop, size_spin, "value",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);

            var reset_btn = new Gtk.Button.with_label (_("Reset"));
            reset_btn.set_tooltip_text (_("Use the built-in font and size"));

            var vm_ref = new WeakObjectRef (vm);
            var btn_ref = new WeakObjectRef (font_btn);
            bool syncing = false;
            FontRowSync sync_button = () => {
                var v = vm_ref.get_obj () as PrefsViewModel;
                var fb = btn_ref.get_obj () as Gtk.FontDialogButton;
                if (v == null || fb == null) return;
                string fam;
                v.get (family_prop, out fam);
                syncing = true;
                fb.set_font_desc (Pango.FontDescription.from_string (fam != "" ? fam : default_family));
                syncing = false;
            };
            sync_button ();
            vm.notify[family_prop].connect (() => { sync_button (); });
            font_btn.notify["font-desc"].connect ((obj, pspec) => {
                var v = vm_ref.get_obj () as PrefsViewModel;
                var fb = obj as Gtk.FontDialogButton;
                if (syncing || v == null || fb == null || fb.font_desc == null) return;
                string? fam = fb.font_desc.get_family ();
                if (fam != null) {
                    v.set (family_prop, fam == default_family ? "" : fam);
                }
            });
            reset_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as PrefsViewModel;
                if (v == null) return;
                if (family_prop.has_prefix ("code")) {
                    v.reset_code_font ();
                } else {
                    v.reset_interface_font ();
                }
            });

            var controls = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            controls.append (font_btn);
            controls.append (size_spin);
            controls.append (reset_btn);
            grid.attach (lbl, 0, row, 1, 1);
            grid.attach (controls, 1, row, 1, 1);
        }

        /* Code line spacing: a multiple of the code font's normal line height (1.0 = normal). */
        private static void attach_line_spacing_row (Gtk.Grid grid, int row, PrefsViewModel vm) {
            string tooltip = _("Space between lines in diffs and other code views; 1.0 is the font's normal line height");
            var lbl = field_lbl (_("Code line spacing:"));
            lbl.set_tooltip_text (tooltip);
            var spin = new Gtk.SpinButton.with_range (
                SettingsService.MIN_LINE_SPACING, SettingsService.MAX_LINE_SPACING, 0.1);
            spin.set_digits (1);
            spin.set_halign (Gtk.Align.START);
            spin.set_tooltip_text (tooltip);
            spin.update_property (Gtk.AccessibleProperty.LABEL, _("Code line spacing"), -1);
            vm.bind_property ("code-line-spacing", spin, "value",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            grid.attach (lbl, 0, row, 1, 1);
            grid.attach (spin, 1, row, 1, 1);
        }

        private static void bind_radio_group (PrefsViewModel vm, string prop, Gtk.CheckButton?[] radios) {
            var vm_ref = new WeakObjectRef (vm);
            for (int i = 0; i < radios.length; i++) {
                var r = radios[i];
                if (r == null) continue;
                uint idx = (uint) i;
                uint cur;
                vm.get (prop, out cur);
                r.set_active (cur == idx);
                r.toggled.connect ((btn) => {
                    var v = vm_ref.get_obj () as PrefsViewModel;
                    if (v != null && btn.get_active ()) {
                        v.set (prop, idx);
                    }
                });
            }
        }

        private static Gtk.ScrolledWindow wrap_scroll (Gtk.Widget child) {
            var sw = new Gtk.ScrolledWindow ();
            sw.set_vexpand (true);
            sw.set_child (child);
            return sw;
        }

        private static Gtk.Box page_vbox () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 14);
            box.set_margin_top (16); box.set_margin_bottom (16);
            box.set_margin_start (20); box.set_margin_end (20);
            return box;
        }

        private static Gtk.Grid page_grid () {
            var g = new Gtk.Grid ();
            g.set_row_spacing (10);
            g.set_column_spacing (16);
            return g;
        }

        private static Gtk.Label field_lbl (string txt) {
            var l = new Gtk.Label (txt);
            l.set_xalign (0);
            l.set_valign (Gtk.Align.CENTER);
            return l;
        }

        private static Gtk.Widget build_editors_page (PrefsViewModel vm) {
            var box = page_vbox ();
            var g = page_grid ();
            var tab_spin = new Gtk.SpinButton.with_range (1, 16, 1);
            vm.bind_property ("tab-width", tab_spin, "value",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var ctx_spin = new Gtk.SpinButton.with_range (0, 50, 1);
            vm.bind_property ("diff-context-lines", ctx_spin, "value",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var mib_spin = new Gtk.SpinButton.with_range (1, 256, 1);
            vm.bind_property ("max-diff-mib", mib_spin, "value",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var ws_drop = new Gtk.DropDown (new Gtk.StringList ({ _("None"), _("Ignore All"), _("Ignore Change"), _("Ignore EOL") }), null);
            vm.bind_property ("diff-whitespace-index", ws_drop, "selected",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var wrap_chk = new Gtk.CheckButton.with_label (_("Wrap long lines in diff views"));
            vm.bind_property ("diff-word-wrap", wrap_chk, "active",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var compact_chk = new Gtk.CheckButton.with_label (_("Compact diffs (hide unchanged lines)"));
            vm.bind_property ("diff-compact", compact_chk, "active",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);

            g.attach (field_lbl (_("Tab Width:")), 0, 0, 1, 1);
            g.attach (tab_spin, 1, 0, 1, 1);
            g.attach (field_lbl (_("Diff Context Lines:")), 0, 1, 1, 1);
            g.attach (ctx_spin, 1, 1, 1, 1);
            g.attach (field_lbl (_("Whitespace Mode:")), 0, 2, 1, 1);
            g.attach (ws_drop, 1, 2, 1, 1);
            g.attach (field_lbl (_("Max Diff Size (MiB):")), 0, 3, 1, 1);
            g.attach (mib_spin, 1, 3, 1, 1);
            box.append (g);
            box.append (wrap_chk);
            box.append (compact_chk);
            return box;
        }

        private static Gtk.Widget build_commands_page (Gtk.Window window, PrefsViewModel vm) {
            var box = page_vbox ();
            var g = page_grid ();
            var pull_drop = new Gtk.DropDown (new Gtk.StringList ({ _("Merge"), _("Rebase"), _("Fast-forward Only") }), null);
            vm.bind_property ("pull-strategy-index", pull_drop, "selected",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var fetch_spin = new Gtk.SpinButton.with_range (0, 1440, 1);
            vm.bind_property ("auto-fetch-minutes", fetch_spin, "value",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var ord_drop = new Gtk.DropDown (new Gtk.StringList ({ _("Topological"), _("Date") }), null);
            vm.bind_property ("log-order-index", ord_drop, "selected",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var unt_drop = new Gtk.DropDown (new Gtk.StringList ({ _("All"), _("Normal"), _("No") }), null);
            vm.bind_property ("untracked-mode-index", unt_drop, "selected",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var conf_chk = new Gtk.CheckButton.with_label (_("Confirm destructive operations (discard, reset, force-delete)"));
            vm.bind_property ("confirm-destructive", conf_chk, "active",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var sub_upd_drop = new Gtk.DropDown (new Gtk.StringList ({ _("Ask"), _("Always"), _("Never") }), null);
            vm.bind_property ("submodule-auto-update-index", sub_upd_drop, "selected",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);

            g.attach (field_lbl (_("Pull Strategy:")), 0, 0, 1, 1);
            g.attach (pull_drop, 1, 0, 1, 1);
            g.attach (field_lbl (_("Auto-Fetch Minutes (0 = off):")), 0, 1, 1, 1);
            g.attach (fetch_spin, 1, 1, 1, 1);
            g.attach (field_lbl (_("Log Graph Order:")), 0, 2, 1, 1);
            g.attach (ord_drop, 1, 2, 1, 1);
            g.attach (field_lbl (_("Untracked Files:")), 0, 3, 1, 1);
            g.attach (unt_drop, 1, 3, 1, 1);
            g.attach (field_lbl (_("Update Submodules After Switch/Pull:")), 0, 4, 1, 1);
            g.attach (sub_upd_drop, 1, 4, 1, 1);
            box.append (g);
            box.append (conf_chk);
            box.append (build_worktrees_section (window, vm));
            return box;
        }

        /* Commands → Worktrees: where new worktrees go, their folder name, what happens after. */
        private static Gtk.Widget build_worktrees_section (Gtk.Window window, PrefsViewModel vm) {
            var section = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
            section.set_margin_top (8);
            var title = Widgets.make_label (_("Worktrees"), "heading", 0.0f);
            section.append (title);

            var g = page_grid ();
            var loc_drop = new Gtk.DropDown (new Gtk.StringList ({ _("Next to the Repository"), _("In One Folder") }), null);
            vm.bind_property ("worktree-location-index", loc_drop, "selected",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);

            var root_entry = new Gtk.Entry ();
            root_entry.set_placeholder_text (_("Default: ~/worktrees"));
            root_entry.set_hexpand (true);
            vm.bind_property ("worktree-root", root_entry, "text",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            var root_browse = new Gtk.Button.with_label (_("Choose…"));
            root_browse.clicked.connect (() => {
                pick_file_into_entry.begin (win_ref.get_window (), vm_ref.get_obj () as PrefsViewModel, "worktree-root", true);
            });
            var root_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            root_box.append (root_entry);
            root_box.append (root_browse);

            var name_entry = new Gtk.Entry ();
            name_entry.set_hexpand (true);
            name_entry.set_tooltip_text (_("{repo} is the repository's folder, {branch} the branch"));
            vm.bind_property ("worktree-name-pattern", name_entry, "text",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);

            // The folder applies to "In One Folder", the name pattern to "Next to the Repository".
            vm.bind_property ("worktree-location-index", root_box, "sensitive", GLib.BindingFlags.SYNC_CREATE,
                (b, from, ref to) => { to.set_boolean (from.get_uint () == 1); return true; });
            vm.bind_property ("worktree-location-index", name_entry, "sensitive", GLib.BindingFlags.SYNC_CREATE,
                (b, from, ref to) => { to.set_boolean (from.get_uint () == 0); return true; });

            var after_drop = new Gtk.DropDown (new Gtk.StringList ({
                _("Switch This Window to It"), _("Open It in a New Window"), _("Stay Here")
            }), null);
            vm.bind_property ("worktree-after-create-index", after_drop, "selected",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);

            var preview = Widgets.make_label ("", "sg-muted", 0.0f, true, Pango.EllipsizeMode.MIDDLE);
            vm.bind_property ("worktree-path-preview", preview, "label", GLib.BindingFlags.SYNC_CREATE);

            g.attach (field_lbl (_("New Worktrees Go:")), 0, 0, 1, 1);
            g.attach (loc_drop, 1, 0, 1, 1);
            g.attach (field_lbl (_("Folder:")), 0, 1, 1, 1);
            g.attach (root_box, 1, 1, 1, 1);
            g.attach (field_lbl (_("Folder Name:")), 0, 2, 1, 1);
            g.attach (name_entry, 1, 2, 1, 1);
            g.attach (preview, 1, 3, 1, 1);
            g.attach (field_lbl (_("After Creating:")), 0, 4, 1, 1);
            g.attach (after_drop, 1, 4, 1, 1);
            section.append (g);
            return section;
        }

        private static Gtk.Widget build_git_exe_page (Gtk.Window window, PrefsViewModel vm) {
            var box = page_vbox ();
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var entry = new Gtk.Entry ();
            entry.set_placeholder_text (_("Leave blank to resolve 'git' from PATH"));
            entry.set_hexpand (true);
            vm.bind_property ("git-path", entry, "text",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var browse = new Gtk.Button.with_label (_("Browse…"));
            var detect = new Gtk.Button.with_label (_("Check"));
            row.append (field_lbl (_("Git Binary:")));
            row.append (entry);
            row.append (browse);
            row.append (detect);
            box.append (row);

            var status = new Gtk.Label (vm.git_version_status);
            status.set_xalign (0); status.set_wrap (true);
            vm.bind_property ("git-version-status", status, "label", GLib.BindingFlags.SYNC_CREATE);
            box.append (status);

            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            detect.clicked.connect (() => {
                var v = vm_ref.get_obj () as PrefsViewModel;
                if (v != null) v.detect_git_async.begin ();
            });
            browse.clicked.connect (() => {
                pick_file_into_entry.begin (win_ref.get_window (), vm_ref.get_obj () as PrefsViewModel, "git-path", false);
            });
            return box;
        }

        private static async void pick_file_into_entry (
            Gtk.Window? parent,
            PrefsViewModel? vm,
            string prop,
            bool select_folder
        ) {
            if (parent == null || vm == null) {
                return;
            }
            var dlg = new Gtk.FileDialog ();
            try {
                GLib.File? f = select_folder
                    ? yield dlg.select_folder (parent, null)
                    : yield dlg.open (parent, null);
                if (f != null && f.get_path () != null) {
                    vm.set (prop, f.get_path ());
                    if (prop == "git-path") {
                        yield vm.detect_git_async ();
                    }
                }
            } catch (GLib.Error e) {
            }
        }

        private static Gtk.Widget build_git_config_page (PrefsViewModel vm) {
            var box = page_vbox ();
            var g = page_grid ();
            string[] labels = { "user.name:", "user.email:", "init.defaultBranch:", "pull.rebase:", "core.autocrlf:", "http.proxy:" };
            string[] props = { "global-user-name", "global-user-email", "global-init-branch", "global-pull-rebase", "global-core-autocrlf", "global-http-proxy" };
            for (int i = 0; i < labels.length; i++) {
                var e = new Gtk.Entry ();
                e.set_hexpand (true);
                vm.bind_property (props[i], e, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                g.attach (field_lbl (labels[i]), 0, i, 1, 1);
                g.attach (e, 1, i, 1, 1);
            }
            box.append (g);
            var origin = new Gtk.Label (vm.global_config_origins);
            origin.set_xalign (0); origin.set_wrap (true);
            origin.add_css_class ("sg-muted");
            vm.bind_property ("global-config-origins", origin, "label", GLib.BindingFlags.SYNC_CREATE);
            box.append (origin);
            return box;
        }

        private static Gtk.Widget build_auth_page (PrefsViewModel vm) {
            var box = page_vbox ();
            var ssh_lbl = new Gtk.Label (vm.ssh_agent_status);
            ssh_lbl.set_xalign (0); ssh_lbl.set_wrap (true);
            vm.bind_property ("ssh-agent-status", ssh_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            box.append (field_lbl (_("SSH Agent Status:")));
            box.append (ssh_lbl);

            box.append (field_lbl (_("Saved HTTPS Credentials (OS Keyring):")));
            var list = new Gtk.ListBox ();
            list.set_selection_mode (Gtk.SelectionMode.NONE);
            var vm_ref = new WeakObjectRef (vm);
            list.bind_model (vm.saved_credentials, (item) => {
                var cred = item as StoredCredential;
                var row = new Gtk.ListBoxRow ();
                if (cred == null) return row;
                var h = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var lbl = new Gtk.Label ("%s://%s (%s)".printf (
                    cred.protocol, cred.host, cred.username != "" ? cred.username : _("anonymous")
                ));
                lbl.set_xalign (0); lbl.set_hexpand (true);
                var rem = new Gtk.Button.with_label (_("Remove"));
                var c_ref = new WeakObjectRef (cred);
                rem.clicked.connect (() => {
                    var v = vm_ref.get_obj () as PrefsViewModel;
                    var cr = c_ref.get_obj () as StoredCredential;
                    if (v != null && cr != null) v.remove_credential_async.begin (cr);
                });
                h.append (lbl); h.append (rem);
                row.set_child (h);
                return row;
            });
            box.append (list);
            return box;
        }

        private static Gtk.Widget build_ai_page (Gtk.Window window, PrefsViewModel vm) {
            var box = page_vbox ();
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);

            // Privacy info banner
            var info = new Gtk.Label (_ (PrefsViewModel.WHAT_IS_SENT_TEXT));
            info.set_wrap (true); info.set_xalign (0);
            info.add_css_class ("sg-secondary");
            box.append (info);

            // Claude row
            var claude_chk = new Gtk.CheckButton.with_label (_("Enable Claude Code provider"));
            vm.bind_property ("claude-enabled", claude_chk, "active",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var claude_status = new Gtk.Label (vm.claude_version_status);
            claude_status.set_xalign (0); claude_status.add_css_class ("sg-muted");
            vm.bind_property ("claude-version-status", claude_status, "label", GLib.BindingFlags.SYNC_CREATE);
            var claude_detect = new Gtk.Button.with_label (_("Detect"));
            claude_detect.clicked.connect (() => {
                var v = vm_ref.get_obj () as PrefsViewModel;
                if (v != null) v.detect_provider_async.begin (AgentProviderId.CLAUDE_CODE);
            });
            var c_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            c_row.append (claude_chk); c_row.append (claude_status); c_row.append (claude_detect);
            box.append (c_row);

            // Codex row
            var codex_chk = new Gtk.CheckButton.with_label (_("Enable Codex provider (experimental)"));
            vm.bind_property ("codex-enabled", codex_chk, "active",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var codex_status = new Gtk.Label (vm.codex_version_status);
            codex_status.set_xalign (0); codex_status.add_css_class ("sg-muted");
            vm.bind_property ("codex-version-status", codex_status, "label", GLib.BindingFlags.SYNC_CREATE);
            var codex_detect = new Gtk.Button.with_label (_("Detect"));
            codex_detect.clicked.connect (() => {
                var v = vm_ref.get_obj () as PrefsViewModel;
                if (v != null) v.detect_provider_async.begin (AgentProviderId.CODEX);
            });
            var x_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            x_row.append (codex_chk); x_row.append (codex_status); x_row.append (codex_detect);
            box.append (x_row);

            var g = page_grid ();
            var cl_path = new Gtk.Entry ();
            cl_path.set_placeholder_text (_("Optional custom 'claude' path")); cl_path.set_hexpand (true);
            vm.bind_property ("claude-path", cl_path, "text", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var cx_path = new Gtk.Entry ();
            cx_path.set_placeholder_text (_("Optional custom 'codex' path")); cx_path.set_hexpand (true);
            vm.bind_property ("codex-path", cx_path, "text", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var def_prov = new Gtk.DropDown (new Gtk.StringList ({ "Claude Code", _("Codex (Experimental)") }), null);
            vm.bind_property ("default-provider-index", def_prov, "selected", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var eff = new Gtk.DropDown (new Gtk.StringList ({ "low", "medium", "high", "xhigh", "max" }), null);
            vm.bind_property ("default-effort-index", eff, "selected", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var sb = new Gtk.DropDown (new Gtk.StringList ({ _("Workspace Write"), _("Read Only"), _("Full Access") }), null);
            vm.bind_property ("default-sandbox-index", sb, "selected", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var wt_entry = new Gtk.Entry ();
            wt_entry.set_placeholder_text (_("Default: $XDG_DATA_HOME/nogit/worktrees")); wt_entry.set_hexpand (true);
            vm.bind_property ("ai-worktree-root", wt_entry, "text", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            var wt_browse = new Gtk.Button.with_label (_("Choose…"));
            wt_browse.clicked.connect (() => {
                pick_file_into_entry.begin (win_ref.get_window (), vm_ref.get_obj () as PrefsViewModel, "ai-worktree-root", true);
            });
            var wt_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            wt_box.append (wt_entry); wt_box.append (wt_browse);

            g.attach (field_lbl (_("Claude Binary Path:")), 0, 0, 1, 1); g.attach (cl_path, 1, 0, 1, 1);
            g.attach (field_lbl (_("Codex Binary Path:")), 0, 1, 1, 1); g.attach (cx_path, 1, 1, 1, 1);
            g.attach (field_lbl (_("Default Provider:")), 0, 2, 1, 1); g.attach (def_prov, 1, 2, 1, 1);
            g.attach (field_lbl (_("Default Effort:")), 0, 3, 1, 1); g.attach (eff, 1, 3, 1, 1);
            g.attach (field_lbl (_("Default Sandbox:")), 0, 4, 1, 1); g.attach (sb, 1, 4, 1, 1);
            g.attach (field_lbl (_("Worktree Root:")), 0, 5, 1, 1); g.attach (wt_box, 1, 5, 1, 1);
            box.append (g);
            return box;
        }

        private static Gtk.Widget build_privacy_page (Gtk.Window window, PrefsViewModel vm) {
            var box = page_vbox ();
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);

            var af_chk = new Gtk.CheckButton.with_label (_("Enable background remote auto-fetch"));
            vm.bind_property ("auto-fetch-enabled", af_chk, "active",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            box.append (af_chk);

            var preset_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var forget_btn = new Gtk.Button.with_label (_("Forget confirmed AI presets"));
            var p_lbl = new Gtk.Label (vm.confirmed_presets_summary);
            p_lbl.add_css_class ("sg-muted");
            vm.bind_property ("confirmed-presets-summary", p_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            forget_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as PrefsViewModel;
                if (v != null) v.forget_confirmed_presets ();
            });
            preset_row.append (forget_btn); preset_row.append (p_lbl);
            box.append (preset_row);

            var clear_btn = new Gtk.Button.with_label (_("Clear agent transcripts…"));
            clear_btn.add_css_class ("sg-danger-btn");
            clear_btn.clicked.connect (() => {
                confirm_clear_transcripts.begin (win_ref.get_window (), vm_ref.get_obj () as PrefsViewModel);
            });
            box.append (clear_btn);
            return box;
        }

        private static async void confirm_clear_transcripts (Gtk.Window? parent, PrefsViewModel? vm) {
            if (vm == null) return;
            bool ok = yield Confirm.ask (
                parent,
                _("Clear Agent Transcripts?"),
                _("Delete all saved events.jsonl agent transcript files from local storage?"),
                _("Clear Transcripts"),
                _("Cancel")
            );
            if (ok) {
                vm.clear_agent_transcripts ();
            }
        }

        private static Gtk.Widget build_low_level_page (PrefsViewModel vm) {
            var box = page_vbox ();
            var list = new Gtk.ListBox ();
            list.set_selection_mode (Gtk.SelectionMode.NONE);
            var vm_ref = new WeakObjectRef (vm);
            list.bind_model (vm.low_level_rows, (item) => {
                var row_vm = item as LowLevelPrefRow;
                var row = new Gtk.ListBoxRow ();
                if (row_vm == null) return row;
                var h = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var kl = new Gtk.Label (row_vm.key);
                kl.set_width_chars (28); kl.set_xalign (0);
                var vl = new Gtk.Label (row_vm.current_value);
                vl.set_xalign (0); vl.set_hexpand (true);
                vl.set_ellipsize (Pango.EllipsizeMode.END);
                vl.add_css_class (row_vm.is_modified ? "sg-badge-ahead" : "sg-muted");
                var reset = new Gtk.Button.with_label (_("Reset"));
                reset.set_sensitive (row_vm.is_modified);
                string key_copy = row_vm.key;
                reset.clicked.connect (() => {
                    var v = vm_ref.get_obj () as PrefsViewModel;
                    if (v != null) v.reset_low_level_key (key_copy);
                });
                h.append (kl); h.append (vl); h.append (reset);
                row.set_child (h);
                return row;
            });
            box.append (list);
            return box;
        }
    }
}
