using NoGit.Core;
using NoGit.Fixtures;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /** Workflow dialogs sharing dialogs_workflow.ui: interactive rebase, merge/rebase/cherry-pick, git-flow. */
    public class WorkflowDialogView : View {
        public MergeRebaseCherryPickViewModel? mrc_vm { get; private set; }
        public RebasePlanViewModel? rebase_vm { get; private set; }
        public GitFlowDialogViewModel? git_flow_vm { get; private set; }

        protected override bool owns_title {
            get { return screen_id == "interactive_rebase" && rebase_vm != null; }
        }

        public override bool is_loading {
            get { return rebase_vm != null && rebase_vm.loading; }
        }

        protected override void configure () {
            if (screen_id == "merge_rebase_cherrypick" && context != null && context.session != null) {
                mrc_vm = new MergeRebaseCherryPickViewModel (
                    context.session,
                    context.mrc_initial_mode,
                    context.mrc_initial_commits
                );
            } else if (screen_id == "interactive_rebase" && context != null && context.session != null) {
                rebase_vm = new RebasePlanViewModel (
                    context.session,
                    context.rebase_base_ref ?? ""
                );
            } else if (screen_id == "git_flow" && context != null && context.session != null) {
                git_flow_vm = new GitFlowDialogViewModel (context.session);
            }
            configure_dialog_workflow (builder, screen_id, window, mrc_vm, rebase_vm, git_flow_vm);
        }

        protected override void cleanup () {
            if (mrc_vm != null) {
                mrc_vm.dispose_vm ();
                mrc_vm = null;
            }
            if (rebase_vm != null) {
                rebase_vm.dispose_vm ();
                rebase_vm = null;
            }
            if (git_flow_vm != null) {
                git_flow_vm.dispose_vm ();
                git_flow_vm = null;
            }
        }

        internal static void configure_dialog_workflow (
            Gtk.Builder builder,
            string screen_id,
            Gtk.Window window,
            MergeRebaseCherryPickViewModel? mrc_vm = null,
            RebasePlanViewModel? rebase_vm = null,
            GitFlowDialogViewModel? gf_vm = null
        ) {
            if (screen_id == "interactive_rebase") {
                if (rebase_vm != null) {
                    configure_interactive_rebase_live (builder, window, rebase_vm);
                    return;
                }
                var graph_commits = SampleData.graph_commits ();
                var rebase_list = builder.get_object ("rebase_commits_list") as Gtk.ListBox;
                if (rebase_list != null) {
                    Widgets.clear_listbox (rebase_list);
                    string[] actions = { "Pick", "Squash", "Reword", "Edit", "Drop" };
                    string[] action_css = {
                        "sg-badge-pass",
                        "sg-badge-ahead",
                        "sg-pill-local",
                        "sg-pill-tag",
                        "sg-badge-conflict"
                    };
                    int[] indices = { 0, 3, 6, 2, 7 };
                    for (int idx = 0; idx < actions.length; idx++) {
                        var commit = graph_commits.get (indices[idx]);
                        var row = new Gtk.ListBoxRow ();
                        if (idx % 2 == 1) {
                            row.add_css_class ("sg-row-alt");
                        }
                        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                        box.append (Widgets.make_pill (actions[idx], action_css[idx], 80));
                        box.append (Widgets.make_label (commit.sha, "sg-secondary", 0.0f, false, null, false, 74));
                        box.append (Widgets.make_label (commit.subject, null, 0.0f, true, Pango.EllipsizeMode.END));
                        box.append (Widgets.make_label (commit.author, "sg-muted", 0.0f, false, Pango.EllipsizeMode.END, false, 130));
                        row.set_child (box);
                        rebase_list.append (row);
                    }
                    Widgets.select_row (rebase_list, 0);
                }

                var msg_tv = builder.get_object ("rebase_message_view") as Gtk.TextView;
                if (msg_tv != null) {
                    msg_tv.get_buffer ().set_text (
                        "Bind Ctrl+Shift+P to propulsion preset & shortcut tooltips\n\n" +
                        "Adds keyboard command shortcuts for stage ignition presets and overlay tooltips on the throttle slider.\n\n" +
                        "Co-authored-by: Clara Lindqvist <clara@orbital.example>",
                        -1
                    );
                }
                ViewHelpers.wire_close_button (builder, "rebase_cancel_btn", window);
            } else if (screen_id == "merge_rebase_cherrypick") {
                configure_mrc_dialog (builder, window, mrc_vm);
            } else if (screen_id == "git_flow") {
                configure_git_flow_dialog (builder, window, gf_vm);
            } else if (screen_id == "credential_helper") {
                ViewHelpers.wire_close_button (builder, "cred_cancel_btn", window);
            }
        }

        private static void configure_mrc_dialog (
            Gtk.Builder builder,
            Gtk.Window window,
            MergeRebaseCherryPickViewModel? vm
        ) {
            ViewHelpers.wire_close_button (builder, "mrc_cancel_btn", window);
            Escape.close_on_escape (window);

            var cs_btn = builder.get_object ("mrc_conflict_solver_btn") as Gtk.Button;
            if (cs_btn != null) {
                var win_ref = new WeakWindowRef (window);
                cs_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        var owner = w.get_transient_for () ?? w;
                        if (vm != null && vm.session.operation.conflicted_paths.size > 0) {
                            ToolActions.open (
                                owner,
                                "conflict_solver",
                                new FileTarget (vm.session.operation.conflicted_paths.get (0))
                            );
                        } else {
                            View.open_from (owner, "conflict_solver", false, false);
                        }
                    }
                });
            }

            if (vm == null) {
                return;
            }

            var mode_merge = builder.get_object ("mrc_mode_merge") as Gtk.ToggleButton;
            var mode_rebase = builder.get_object ("mrc_mode_rebase") as Gtk.ToggleButton;
            var mode_cp = builder.get_object ("mrc_mode_cherrypick") as Gtk.ToggleButton;
            var source_row = builder.get_object ("mrc_source_row") as Gtk.Widget;
            var source_dd = builder.get_object ("mrc_source_dropdown") as Gtk.DropDown;
            var target_lbl = builder.get_object ("mrc_target_label") as Gtk.Label;
            var desc_lbl = builder.get_object ("mrc_desc_label") as Gtk.Label;
            var opts_box = builder.get_object ("mrc_merge_options_box") as Gtk.Widget;
            var r_noff = builder.get_object ("mrc_radio_merge_commit") as Gtk.CheckButton;
            var r_ff = builder.get_object ("mrc_radio_fast_forward") as Gtk.CheckButton;
            var r_ffo = builder.get_object ("mrc_radio_ff_only") as Gtk.CheckButton;
            var r_sq = builder.get_object ("mrc_radio_squash") as Gtk.CheckButton;
            var msg_box = builder.get_object ("mrc_message_box") as Gtk.Widget;
            var msg_entry = builder.get_object ("mrc_message_entry") as Gtk.Entry;
            var autostash_chk = builder.get_object ("mrc_autostash_check") as Gtk.CheckButton;
            var val_lbl = builder.get_object ("mrc_validation_label") as Gtk.Label;
            var preview_cnt_lbl = builder.get_object ("mrc_preview_count_label") as Gtk.Label;
            var preview_list = builder.get_object ("mrc_preview_list") as Gtk.ListBox;
            var action_btn = builder.get_object ("mrc_merge_btn") as Gtk.Button;

            var op_card = builder.get_object ("mrc_op_card") as Gtk.Widget;
            var op_title_lbl = builder.get_object ("mrc_op_title_label") as Gtk.Label;
            var op_badge_lbl = builder.get_object ("mrc_op_badge_label") as Gtk.Label;
            var op_detail_lbl = builder.get_object ("mrc_op_detail_label") as Gtk.Label;
            var cont_btn = builder.get_object ("mrc_continue_btn") as Gtk.Button;
            var skip_btn = builder.get_object ("mrc_skip_btn") as Gtk.Button;
            var abort_btn = builder.get_object ("mrc_abort_btn") as Gtk.Button;

            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);

            // Sync initial mode toggle buttons
            var sync_mode_toggles = new bool[1];
            sync_mode_toggles[0] = false;
            if (mode_merge != null && mode_rebase != null && mode_cp != null) {
                if (vm.mode == MergeRebaseCherryPickViewModel.MODE_REBASE) {
                    mode_rebase.set_active (true);
                } else if (vm.mode == MergeRebaseCherryPickViewModel.MODE_CHERRYPICK) {
                    mode_cp.set_active (true);
                } else {
                    mode_merge.set_active (true);
                }
                mode_merge.toggled.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    if (v != null && mode_merge.get_active () && !sync_mode_toggles[0]) {
                        v.mode = MergeRebaseCherryPickViewModel.MODE_MERGE;
                    }
                });
                mode_rebase.toggled.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    if (v != null && mode_rebase.get_active () && !sync_mode_toggles[0]) {
                        v.mode = MergeRebaseCherryPickViewModel.MODE_REBASE;
                    }
                });
                mode_cp.toggled.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    if (v != null && mode_cp.get_active () && !sync_mode_toggles[0]) {
                        v.mode = MergeRebaseCherryPickViewModel.MODE_CHERRYPICK;
                    }
                });
            }

            // Populate source dropdown & keep synchronized
            if (source_dd != null) {
                var dd_ref = new WeakObjectRef (source_dd);
                var syncing_src = new bool[1];
                syncing_src[0] = false;
                sync_mrc_dropdown (source_dd, vm, syncing_src);
                vm.sources_changed.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    var dd = dd_ref.get_obj () as Gtk.DropDown;
                    if (v != null && dd != null) {
                        sync_mrc_dropdown (dd, v, syncing_src);
                    }
                });
                source_dd.notify["selected"].connect (() => {
                    if (syncing_src[0]) {
                        return;
                    }
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    var dd = dd_ref.get_obj () as Gtk.DropDown;
                    if (v == null || dd == null) {
                        return;
                    }
                    uint idx = dd.get_selected ();
                    if (idx < v.sources.size) {
                        v.selected_source = v.sources.get ((int) idx);
                    }
                });
            }

            if (source_row != null) {
                vm.bind_property ("show-source-row", source_row, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (target_lbl != null) {
                vm.bind_property ("current-head-label", target_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (desc_lbl != null) {
                vm.bind_property ("description-text", desc_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (opts_box != null) {
                vm.bind_property ("show-merge-options", opts_box, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (msg_box != null) {
                vm.bind_property ("show-merge-message", msg_box, "visible", GLib.BindingFlags.SYNC_CREATE);
            }

            // Merge mode radios
            var syncing_radios = new bool[1];
            syncing_radios[0] = false;
            apply_merge_mode_to_radios (vm.merge_mode, r_noff, r_ff, r_ffo, r_sq, syncing_radios);
            if (r_noff != null) {
                r_noff.toggled.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    if (v != null && r_noff.get_active () && !syncing_radios[0]) {
                        v.merge_mode = MergeMode.NO_FF;
                    }
                });
            }
            if (r_ff != null) {
                r_ff.toggled.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    if (v != null && r_ff.get_active () && !syncing_radios[0]) {
                        v.merge_mode = MergeMode.DEFAULT;
                    }
                });
            }
            if (r_ffo != null) {
                r_ffo.toggled.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    if (v != null && r_ffo.get_active () && !syncing_radios[0]) {
                        v.merge_mode = MergeMode.FF_ONLY;
                    }
                });
            }
            if (r_sq != null) {
                r_sq.toggled.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    if (v != null && r_sq.get_active () && !syncing_radios[0]) {
                        v.merge_mode = MergeMode.SQUASH;
                    }
                });
            }

            // Merge commit message
            if (msg_entry != null) {
                var e_ref = new WeakObjectRef (msg_entry);
                var syncing_msg = new bool[1];
                syncing_msg[0] = true;
                msg_entry.set_text (vm.merge_message);
                syncing_msg[0] = false;
                vm.notify["merge-message"].connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    var e = e_ref.get_obj () as Gtk.Entry;
                    if (v != null && e != null && e.get_text () != v.merge_message) {
                        syncing_msg[0] = true;
                        e.set_text (v.merge_message);
                        syncing_msg[0] = false;
                    }
                });
                msg_entry.changed.connect (() => {
                    if (syncing_msg[0]) {
                        return;
                    }
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    var e = e_ref.get_obj () as Gtk.Entry;
                    if (v != null && e != null) {
                        v.merge_message_custom = true;
                        v.merge_message = e.get_text ();
                    }
                });
            }

            if (autostash_chk != null) {
                vm.bind_property ("autostash", autostash_chk, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }

            if (val_lbl != null) {
                var lbl_ref = new WeakObjectRef (val_lbl);
                vm.notify["validation-message"].connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    var l = lbl_ref.get_obj () as Gtk.Label;
                    if (v != null && l != null) {
                        l.set_text (v.validation_message ?? "");
                        l.set_visible (v.validation_message != null && v.validation_message != "");
                    }
                });
                val_lbl.set_text (vm.validation_message ?? "");
                val_lbl.set_visible (vm.validation_message != null && vm.validation_message != "");
            }

            if (preview_cnt_lbl != null) {
                vm.bind_property ("preview-count-text", preview_cnt_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (preview_list != null) {
                preview_list.bind_model (vm.preview_rows, (obj) => {
                    var item = (MrcPreviewRow) obj;
                    var row = new Gtk.ListBoxRow ();
                    var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                    box.set_margin_start (6);
                    box.set_margin_end (6);
                    box.set_margin_top (3);
                    box.set_margin_bottom (3);
                    if (item.is_more_row) {
                        box.append (Widgets.make_label (item.subject, "sg-muted", 0.0f, true));
                    } else {
                        box.append (Widgets.make_label (item.oid_short, "sg-secondary", 0.0f, false, null, false, 68));
                        box.append (Widgets.make_label (item.subject, null, 0.0f, true, Pango.EllipsizeMode.END));
                        box.append (Widgets.make_label (item.author, "sg-muted", 0.0f, false, Pango.EllipsizeMode.END, false, 110));
                    }
                    row.set_child (box);
                    return row;
                });
            }

            if (action_btn != null) {
                vm.bind_property ("action-label", action_btn, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("can-execute", action_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                action_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    if (w != null && v != null) {
                        run_mrc_execute.begin (w, v);
                    }
                });
            }

            // Bottom operation status card
            if (op_card != null) {
                vm.bind_property ("op-active", op_card, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (op_title_lbl != null) {
                vm.bind_property ("op-title", op_title_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (op_badge_lbl != null) {
                vm.bind_property ("op-badge", op_badge_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (op_detail_lbl != null) {
                vm.bind_property ("op-detail", op_detail_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (cs_btn != null) {
                vm.bind_property ("op-has-conflicts", cs_btn, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (cont_btn != null) {
                vm.bind_property ("op-can-continue", cont_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                cont_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    var w = win_ref.get_window ();
                    if (v != null) {
                        HistoryCommands.execute_continue_operation.begin (v.session, (o, r) => {
                            var out_res = HistoryCommands.execute_continue_operation.end (r);
                            var w2 = win_ref.get_window ();
                            if (w2 != null && out_res != null && out_res.ok && v.session.operation.kind == RepoState.CLEAN) {
                                w2.close ();
                            }
                        });
                    }
                    if (w != null) {}
                });
            }
            if (skip_btn != null) {
                vm.bind_property ("op-can-skip", skip_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                skip_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    var w = win_ref.get_window ();
                    if (v != null && w != null) {
                        var owner = w.get_transient_for () ?? w;
                        ((Gtk.Widget) owner).activate_action ("repo.skip_operation", null);
                    }
                });
            }
            if (abort_btn != null) {
                vm.bind_property ("op-can-abort", abort_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                abort_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as MergeRebaseCherryPickViewModel;
                    var w = win_ref.get_window ();
                    if (v != null && w != null) {
                        var owner = w.get_transient_for () ?? w;
                        ((Gtk.Widget) owner).activate_action ("repo.abort_operation", null);
                    }
                });
            }
        }

        private static void sync_mrc_dropdown (
            Gtk.DropDown dd,
            MergeRebaseCherryPickViewModel vm,
            bool[] syncing
        ) {
            syncing[0] = true;
            var model = new Gtk.StringList (null);
            int sel = 0;
            for (int i = 0; i < vm.sources.size; i++) {
                string s = vm.sources.get (i);
                model.append (s);
                if (s == vm.selected_source) {
                    sel = i;
                }
            }
            dd.set_model (model);
            dd.set_selected ((uint) sel);
            syncing[0] = false;
        }

        private static void apply_merge_mode_to_radios (
            MergeMode mode,
            Gtk.CheckButton? r_noff,
            Gtk.CheckButton? r_ff,
            Gtk.CheckButton? r_ffo,
            Gtk.CheckButton? r_sq,
            bool[] syncing
        ) {
            syncing[0] = true;
            if (mode == MergeMode.NO_FF && r_noff != null) {
                r_noff.set_active (true);
            } else if (mode == MergeMode.FF_ONLY && r_ffo != null) {
                r_ffo.set_active (true);
            } else if (mode == MergeMode.SQUASH && r_sq != null) {
                r_sq.set_active (true);
            } else if (r_ff != null) {
                r_ff.set_active (true);
            }
            syncing[0] = false;
        }

        private static async void run_mrc_execute (Gtk.Window dlg, MergeRebaseCherryPickViewModel vm) {
            var dlg_ref = new WeakWindowRef (dlg);
            var owner = dlg.get_transient_for () ?? dlg;
            var owner_ref = new WeakWindowRef (owner);

            bool started = false;
            if (vm.mode == MergeRebaseCherryPickViewModel.MODE_MERGE) {
                var req = new MergeRequest () {
                    target = vm.selected_source,
                    mode = vm.merge_mode,
                    message = (vm.merge_mode == MergeMode.NO_FF && vm.merge_message.strip () != "")
                        ? vm.merge_message.strip ()
                        : null,
                    autostash = vm.autostash
                };
                started = yield HistoryActions.run_merge_flow (dlg, vm.session, req, owner);
            } else if (vm.mode == MergeRebaseCherryPickViewModel.MODE_REBASE) {
                var req = new RebaseRequest () {
                    upstream = vm.selected_source,
                    autostash = vm.autostash
                };
                started = yield HistoryActions.run_rebase_flow (dlg, vm.session, req);
            } else {
                started = yield HistoryActions.run_cherry_pick_flow (dlg, vm.session, vm.selected_commits);
            }

            var w = dlg_ref.get_window ();
            if (w != null && (started || vm.session.operation.kind != RepoState.CLEAN)) {
                w.close ();
            }
            // Keep owner_ref referenced only through flow
            var _keep = owner_ref.get_window ();
            if (_keep == null) {}
        }

        // ---- Live Interactive Rebase binding ---------------------------------------------------

        private static void configure_interactive_rebase_live (
            Gtk.Builder builder,
            Gtk.Window window,
            RebasePlanViewModel vm
        ) {
            ViewHelpers.wire_close_button (builder, "rebase_cancel_btn", window);
            Escape.close_on_escape (window);

            var title_lbl = builder.get_object ("rebase_title_label") as Gtk.Label;
            var onto_lbl = builder.get_object ("rebase_onto_label") as Gtk.Label;
            var warn_box = builder.get_object ("rebase_warning_box") as Gtk.Box;
            var warn_lbl = builder.get_object ("rebase_warning_label") as Gtk.Label;
            var toolbar = builder.get_object ("rebase_toolbar_box") as Gtk.Box;
            var list = builder.get_object ("rebase_commits_list") as Gtk.ListBox;
            var msg_title_lbl = builder.get_object ("rebase_msg_title_label") as Gtk.Label;
            var msg_tv = builder.get_object ("rebase_message_view") as Gtk.TextView;
            var credit_chk = builder.get_object ("rebase_credit_contributors_check") as Gtk.CheckButton;
            var summary_lbl = builder.get_object ("rebase_summary_label") as Gtk.Label;
            var start_btn = builder.get_object ("rebase_start_btn") as Gtk.Button;

            if (title_lbl != null) {
                vm.bind_property ("header-title", title_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            vm.bind_property ("header-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
            if (onto_lbl != null) {
                onto_lbl.set_ellipsize (Pango.EllipsizeMode.MIDDLE);
                onto_lbl.set_max_width_chars (28);
                vm.bind_property ("onto-label", onto_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("onto-label", onto_lbl, "tooltip-text", GLib.BindingFlags.SYNC_CREATE);
            }
            if (msg_title_lbl != null) {
                vm.bind_property ("message-title", msg_title_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (summary_lbl != null) {
                vm.bind_property ("summary-text", summary_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (credit_chk != null) {
                vm.bind_property ("credit-contributors", credit_chk, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (start_btn != null) {
                vm.bind_property ("can-start", start_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            }

            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            var list_ref = new WeakObjectRef (list);
            var warn_box_ref = new WeakObjectRef (warn_box);
            var warn_lbl_ref = new WeakObjectRef (warn_lbl);

            // Dynamic Fixup & Move Up/Down toolbar buttons (live only so static UI demo stays untouched)
            Gtk.Button? up_btn = null;
            Gtk.Button? down_btn = null;
            Gtk.Button? fixup_btn = null;
            if (toolbar != null) {
                var reword_btn = builder.get_object ("rebase_reword_btn") as Gtk.Button;
                fixup_btn = new Gtk.Button.with_label (_("Fixup"));
                if (reword_btn != null) {
                    toolbar.insert_child_after (fixup_btn, reword_btn);
                } else {
                    toolbar.append (fixup_btn);
                }
                up_btn = new Gtk.Button.from_icon_name ("go-up-symbolic");
                up_btn.set_tooltip_text (_("Move Up (Alt+Up)"));
                down_btn = new Gtk.Button.from_icon_name ("go-down-symbolic");
                down_btn.set_tooltip_text (_("Move Down (Alt+Down)"));
                toolbar.append (up_btn);
                toolbar.append (down_btn);
            }

            // Warning / validation banner sync
            sync_rebase_warning (vm, warn_box, warn_lbl);
            vm.notify["validation-error"].connect (() => {
                sync_rebase_warning (
                    vm_ref.get_obj () as RebasePlanViewModel,
                    warn_box_ref.get_obj () as Gtk.Box,
                    warn_lbl_ref.get_obj () as Gtk.Label
                );
            });
            vm.notify["warning-text"].connect (() => {
                sync_rebase_warning (
                    vm_ref.get_obj () as RebasePlanViewModel,
                    warn_box_ref.get_obj () as Gtk.Box,
                    warn_lbl_ref.get_obj () as Gtk.Label
                );
            });

            // Toolbar button handlers
            string[] btn_ids = {
                "rebase_pick_btn", "rebase_reword_btn", "rebase_squash_btn",
                "rebase_edit_btn", "rebase_drop_btn"
            };
            RebaseAction[] btn_acts = {
                RebaseAction.PICK, RebaseAction.REWORD, RebaseAction.SQUASH,
                RebaseAction.EDIT, RebaseAction.DROP
            };
            for (int i = 0; i < btn_ids.length; i++) {
                var b = builder.get_object (btn_ids[i]) as Gtk.Button;
                if (b != null) {
                    RebaseAction act = btn_acts[i];
                    b.clicked.connect (() => {
                        var v = vm_ref.get_obj () as RebasePlanViewModel;
                        if (v != null && v.selected_index >= 0) {
                            v.set_action (v.selected_index, act);
                        }
                    });
                }
            }
            if (fixup_btn != null) {
                fixup_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RebasePlanViewModel;
                    if (v != null && v.selected_index >= 0) {
                        v.set_action (v.selected_index, RebaseAction.FIXUP);
                    }
                });
            }
            if (up_btn != null) {
                up_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RebasePlanViewModel;
                    if (v != null && v.selected_index > 0) {
                        v.move_row (v.selected_index, v.selected_index - 1);
                    }
                });
            }
            if (down_btn != null) {
                down_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RebasePlanViewModel;
                    if (v != null && v.selected_index >= 0 && v.selected_index + 1 < v.rows.size) {
                        v.move_row (v.selected_index, v.selected_index + 1);
                    }
                });
            }

            // Rows sync
            var syncing_list = new bool[1];
            syncing_list[0] = false;
            rebuild_rebase_rows (list, vm, syncing_list);
            vm.rows_changed.connect (() => {
                rebuild_rebase_rows (
                    list_ref.get_obj () as Gtk.ListBox,
                    vm_ref.get_obj () as RebasePlanViewModel,
                    syncing_list
                );
            });
            if (list != null) {
                list.row_selected.connect ((row) => {
                    if (syncing_list[0] || row == null) {
                        return;
                    }
                    var v = vm_ref.get_obj () as RebasePlanViewModel;
                    if (v != null) {
                        v.selected_index = row.get_index ();
                    }
                });

                // Alt+Up / Alt+Down and P/R/S/F/E/D shortcuts when focus is in commit list
                var key_ctrl = new Gtk.EventControllerKey ();
                key_ctrl.key_pressed.connect ((keyval, keycode, state) => {
                    var v = vm_ref.get_obj () as RebasePlanViewModel;
                    if (v == null || v.selected_index < 0) {
                        return false;
                    }
                    bool alt = (state & Gdk.ModifierType.ALT_MASK) != 0;
                    if (alt && keyval == Gdk.Key.Up) {
                        v.move_row (v.selected_index, v.selected_index - 1);
                        return true;
                    }
                    if (alt && keyval == Gdk.Key.Down) {
                        v.move_row (v.selected_index, v.selected_index + 1);
                        return true;
                    }
                    if ((state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK)) != 0) {
                        return false;
                    }
                    switch (Gdk.keyval_to_lower (keyval)) {
                        case 'p': v.set_action (v.selected_index, RebaseAction.PICK); return true;
                        case 'r': v.set_action (v.selected_index, RebaseAction.REWORD); return true;
                        case 's': v.set_action (v.selected_index, RebaseAction.SQUASH); return true;
                        case 'f': v.set_action (v.selected_index, RebaseAction.FIXUP); return true;
                        case 'e': v.set_action (v.selected_index, RebaseAction.EDIT); return true;
                        case 'd': v.set_action (v.selected_index, RebaseAction.DROP); return true;
                        default: return false;
                    }
                });
                list.add_controller (key_ctrl);
            }

            // Consolidated message TextView wiring
            if (msg_tv != null) {
                var buf = msg_tv.get_buffer ();
                var tv_ref = new WeakObjectRef (msg_tv);
                var buf_ref = new WeakObjectRef (buf);
                vm.message_editor_sync.connect ((txt, editable, title) => {
                    var tv = tv_ref.get_obj () as Gtk.TextView;
                    var b = buf_ref.get_obj () as Gtk.TextBuffer;
                    if (tv == null || b == null) {
                        return;
                    }
                    tv.set_editable (editable);
                    Gtk.TextIter s, e;
                    b.get_bounds (out s, out e);
                    if (b.get_text (s, e, false) != txt) {
                        b.set_data<bool> ("nogit-rebase-sync", true);
                        b.set_text (txt, -1);
                        b.set_data<bool> ("nogit-rebase-sync", false);
                    }
                });
                buf.changed.connect ((b) => {
                    if (b.get_data<bool> ("nogit-rebase-sync")) {
                        return;
                    }
                    var v = vm_ref.get_obj () as RebasePlanViewModel;
                    if (v != null) {
                        Gtk.TextIter s, e;
                        b.get_bounds (out s, out e);
                        v.update_selected_message (b.get_text (s, e, false));
                    }
                });
            }

            if (start_btn != null) {
                var btn_ref = new WeakObjectRef (start_btn);
                start_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as RebasePlanViewModel;
                    var btn = btn_ref.get_obj () as Gtk.Button;
                    if (w != null && v != null) {
                        run_interactive_rebase_start.begin (w, v, btn);
                    }
                });
            }
        }

        private static void sync_rebase_warning (
            RebasePlanViewModel? vm,
            Gtk.Box? box,
            Gtk.Label? lbl
        ) {
            if (vm == null || box == null || lbl == null) {
                return;
            }
            string? msg = vm.validation_error ?? vm.warning_text;
            if (msg != null && msg != "") {
                lbl.set_text (msg);
                box.set_visible (true);
            } else {
                box.set_visible (false);
            }
        }

        private static void rebuild_rebase_rows (
            Gtk.ListBox? list,
            RebasePlanViewModel? vm,
            bool[] syncing
        ) {
            if (list == null || vm == null) {
                return;
            }
            syncing[0] = true;
            Widgets.clear_listbox (list);
            var vm_ref = new WeakObjectRef (vm);

            string[] action_labels = { "Pick", "Reword", "Squash", "Fixup", "Edit", "Drop" };
            for (int i = 0; i < vm.rows.size; i++) {
                var item = vm.rows.get (i);
                var row = new Gtk.ListBoxRow ();
                if (i % 2 == 1) {
                    row.add_css_class ("sg-row-alt");
                }
                var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);

                var act_dd = new Gtk.DropDown (new Gtk.StringList (action_labels), null);
                act_dd.set_selected ((uint) item.action);
                act_dd.set_size_request (92, -1);
                act_dd.add_css_class (item.action.badge_css ());
                int row_idx = i;
                act_dd.notify["selected"].connect ((obj, pspec) => {
                    var dd = obj as Gtk.DropDown;
                    var v = vm_ref.get_obj () as RebasePlanViewModel;
                    if (v != null && dd != null) {
                        uint sel = dd.get_selected ();
                        if (sel < 6 && v.rows.get (row_idx).action != (RebaseAction) sel) {
                            v.set_action (row_idx, (RebaseAction) sel);
                        }
                    }
                });
                box.append (act_dd);
                box.append (Widgets.make_label (item.short_oid, "sg-secondary", 0.0f, false, null, false, 74));
                if (item.already_pushed) {
                    box.append (Widgets.make_pill ("Pushed", "sg-badge-ahead", 60));
                }
                box.append (Widgets.make_label (item.subject, null, 0.0f, true, Pango.EllipsizeMode.END));
                box.append (Widgets.make_label (item.author_name, "sg-muted", 0.0f, false, Pango.EllipsizeMode.END, false, 130));
                row.set_child (box);

                // Drag & drop reorder
                var drag = new Gtk.DragSource ();
                drag.set_actions (Gdk.DragAction.MOVE);
                drag.prepare.connect ((src, x, y) => {
                    var val = GLib.Value (typeof (string));
                    val.set_string (row_idx.to_string ());
                    return new Gdk.ContentProvider.for_value (val);
                });
                row.add_controller (drag);

                var drop = new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE);
                drop.drop.connect ((target, val, x, y) => {
                    var v = vm_ref.get_obj () as RebasePlanViewModel;
                    if (v != null && val.holds (typeof (string))) {
                        int from_i = int.parse (val.get_string ());
                        if (from_i >= 0 && from_i < v.rows.size && from_i != row_idx) {
                            v.move_row (from_i, row_idx);
                            return true;
                        }
                    }
                    return false;
                });
                row.add_controller (drop);

                list.append (row);
            }

            if (vm.selected_index >= 0 && vm.selected_index < vm.rows.size) {
                Widgets.select_row (list, vm.selected_index);
            }
            syncing[0] = false;
        }

        private static async void run_interactive_rebase_start (
            Gtk.Window dlg,
            RebasePlanViewModel vm,
            Gtk.Button? start_btn
        ) {
            var dlg_ref = new WeakWindowRef (dlg);
            if (vm.all_dropped) {
                bool drop_ok = yield Confirm.ask (
                    dlg,
                    _("Drop All Commits?"),
                    _("Every commit in this interactive rebase plan is marked Drop. All of them will be removed from '%s'.").printf (
                        vm.branch_name
                    ),
                    _("Drop All and Rebase"),
                    _("Cancel")
                );
                var w_chk = dlg_ref.get_window ();
                if (!drop_ok || w_chk == null) {
                    return;
                }
            }

            RebaseRequest? req = null;
            try {
                req = vm.build_request ();
            } catch (GLib.Error e) {
                var w_err = dlg_ref.get_window ();
                if (w_err != null) {
                    yield Confirm.inform (w_err, _("Cannot Start Interactive Rebase"), e.message);
                }
                return;
            }

            if (start_btn != null) {
                start_btn.set_sensitive (false);
            }
            bool ok = yield HistoryActions.run_rebase_flow (dlg, vm.session, req);
            var w = dlg_ref.get_window ();
            if (w != null) {
                if (ok || vm.session.operation.kind != RepoState.CLEAN) {
                    w.close ();
                } else if (start_btn != null) {
                    start_btn.set_sensitive (true);
                }
            }
        }

        // ---- Git-Flow Dialog binding -----------------------------------------------------------

        private static void configure_git_flow_dialog (
            Gtk.Builder builder,
            Gtk.Window window,
            GitFlowDialogViewModel? vm
        ) {
            ViewHelpers.wire_close_button (builder, "gf_cancel_btn", window);
            Escape.close_on_escape (window);
            if (vm == null) {
                ViewHelpers.wire_close_button (builder, "gf_save_btn", window);
                return;
            }

            var m_dd = builder.get_object ("gf_master_dropdown") as Gtk.DropDown;
            var d_dd = builder.get_object ("gf_develop_dropdown") as Gtk.DropDown;
            var note_lbl = builder.get_object ("gf_develop_note_label") as Gtk.Label;
            var fe = builder.get_object ("gf_feature_entry") as Gtk.Entry;
            var re = builder.get_object ("gf_release_entry") as Gtk.Entry;
            var he = builder.get_object ("gf_hotfix_entry") as Gtk.Entry;
            var se = builder.get_object ("gf_support_entry") as Gtk.Entry;
            var te = builder.get_object ("gf_tag_entry") as Gtk.Entry;
            var err_lbl = builder.get_object ("gf_validation_label") as Gtk.Label;
            var save_btn = builder.get_object ("gf_save_btn") as Gtk.Button;

            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            var err_ref = new WeakObjectRef (err_lbl);

            bind_gf_dropdown (m_dd, vm.master_candidates, vm.master_branch, (val) => {
                var v = vm_ref.get_obj () as GitFlowDialogViewModel;
                if (v != null) v.master_branch = val;
            });
            bind_gf_dropdown (d_dd, vm.develop_candidates, vm.develop_branch, (val) => {
                var v = vm_ref.get_obj () as GitFlowDialogViewModel;
                if (v != null) v.develop_branch = val;
            });

            if (note_lbl != null) {
                vm.bind_property ("develop-note", note_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (fe != null) {
                vm.bind_property ("feature-prefix", fe, "text",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (re != null) {
                vm.bind_property ("release-prefix", re, "text",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (he != null) {
                vm.bind_property ("hotfix-prefix", he, "text",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (se != null) {
                vm.bind_property ("support-prefix", se, "text",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (te != null) {
                vm.bind_property ("versiontag-prefix", te, "text",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (save_btn != null) {
                vm.bind_property ("can-save", save_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                save_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as GitFlowDialogViewModel;
                    var w = win_ref.get_window ();
                    if (v != null && w != null) {
                        save_git_flow_async.begin (w, v);
                    }
                });
            }

            sync_gf_error (vm, err_lbl);
            vm.notify["validation-error"].connect (() => {
                sync_gf_error (vm_ref.get_obj () as GitFlowDialogViewModel, err_ref.get_obj () as Gtk.Label);
            });
        }

        private delegate void GfDropDownSetter (string value);

        private static void bind_gf_dropdown (
            Gtk.DropDown? dd,
            Gee.List<string> items,
            string selected_val,
            owned GfDropDownSetter setter
        ) {
            if (dd == null) return;
            var model = new Gtk.StringList (null);
            uint sel = 0;
            for (int i = 0; i < items.size; i++) {
                string it = items.get (i);
                model.append (it);
                if (it == selected_val) sel = (uint) i;
            }
            dd.set_model (model);
            dd.set_selected (sel);
            dd.notify["selected"].connect ((obj, pspec) => {
                var d = obj as Gtk.DropDown;
                if (d == null) return;
                var so = d.get_selected_item () as Gtk.StringObject;
                if (so != null) setter (so.get_string ());
            });
        }

        private static void sync_gf_error (GitFlowDialogViewModel? vm, Gtk.Label? lbl) {
            if (vm == null || lbl == null) return;
            if (vm.validation_error != null && vm.validation_error != "") {
                lbl.set_text (vm.validation_error);
                lbl.set_visible (true);
            } else {
                lbl.set_visible (false);
            }
        }

        private static async void save_git_flow_async (Gtk.Window dlg, GitFlowDialogViewModel vm) {
            var dlg_ref = new WeakWindowRef (dlg);
            bool ok = yield vm.save ();
            var w = dlg_ref.get_window ();
            if (ok && w != null) {
                w.close ();
            }
        }
    }
}
