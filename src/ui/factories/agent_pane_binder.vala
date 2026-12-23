using NoGit.Core;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    internal class AgentPaneWidgets : GLib.Object {
        public Gtk.Button? new_codex_btn = null;
        public Gtk.Button? new_claude_btn = null;
        public Gtk.Label? sessions_header_label = null;
        public Gtk.Label? active_badge_label = null;
        public Gtk.ListBox? sessions_list = null;

        public Gtk.Label? title_label = null;
        public Gtk.Label? branch_label = null;
        public Gtk.Label? status_badge = null;
        public Gtk.Button? compare_btn = null;
        public Gtk.Button? merge_btn = null;
        public Gtk.Button? open_wt_btn = null;
        public Gtk.Button? header_stop_btn = null;

        public Gtk.ScrolledWindow? log_scroll = null;
        public Gtk.Box? log_box = null;

        public Gtk.DropDown? model_drop = null;
        public Gtk.DropDown? effort_drop = null;
        public Gtk.DropDown? sandbox_drop = null;
        public Gtk.CheckButton? init_submodules_check = null;
        public Gtk.TextView? prompt_view = null;
        public Gtk.Button? mic_btn = null;
        public Gtk.Button? steer_btn = null;
        public Gtk.Button? composer_stop_btn = null;
        public Gtk.Button? resume_btn = null;
    }

    /**
     * Reusable binder connecting an {@link AgentRepoTabViewModel} to either
     * `tool_agent_window.ui` or `main_standard_window.ui#page_agents`.
     * All closures are static and hold weak references only.
     */
    internal class AgentPaneBinder : GLib.Object {

        public static AgentPaneWidgets widgets_from_builder (Gtk.Builder b, string prefix) {
            var w = new AgentPaneWidgets ();
            if (prefix == "agent") {
                w.new_codex_btn = b.get_object ("agent_new_codex_btn") as Gtk.Button;
                w.new_claude_btn = b.get_object ("agent_new_claude_btn") as Gtk.Button;
                w.sessions_header_label = b.get_object ("agent_sessions_header_label") as Gtk.Label;
                w.active_badge_label = b.get_object ("agent_active_badge_label") as Gtk.Label;
                w.sessions_list = b.get_object ("agent_sessions_list") as Gtk.ListBox;
                w.title_label = b.get_object ("agent_title_label") as Gtk.Label;
                w.branch_label = b.get_object ("agent_branch_label") as Gtk.Label;
                w.status_badge = b.get_object ("agent_status_badge") as Gtk.Label;
                w.compare_btn = b.get_object ("agent_compare_btn") as Gtk.Button;
                w.merge_btn = b.get_object ("agent_merge_btn") as Gtk.Button;
                w.open_wt_btn = b.get_object ("agent_open_wt_btn") as Gtk.Button;
                w.header_stop_btn = b.get_object ("agent_header_stop_btn") as Gtk.Button;
                w.log_scroll = b.get_object ("agent_log_scroll") as Gtk.ScrolledWindow;
                w.log_box = b.get_object ("agent_log_box") as Gtk.Box;
                w.model_drop = b.get_object ("agent_model_drop") as Gtk.DropDown;
                w.effort_drop = b.get_object ("agent_effort_drop") as Gtk.DropDown;
                w.sandbox_drop = b.get_object ("agent_sandbox_drop") as Gtk.DropDown;
                w.prompt_view = b.get_object ("agent_prompt_view") as Gtk.TextView;
                w.mic_btn = b.get_object ("agent_mic_btn") as Gtk.Button;
                w.steer_btn = b.get_object ("agent_steer_btn") as Gtk.Button;
                w.composer_stop_btn = b.get_object ("agent_composer_stop_btn") as Gtk.Button;
                w.resume_btn = b.get_object ("agent_resume_btn") as Gtk.Button;
            } else {
                w.new_codex_btn = b.get_object ("%s_new_codex_btn".printf (prefix)) as Gtk.Button;
                w.new_claude_btn = b.get_object ("%s_new_claude_btn".printf (prefix)) as Gtk.Button;
                w.sessions_header_label = b.get_object ("%s_sessions_header_label".printf (prefix)) as Gtk.Label;
                w.sessions_list = b.get_object ("%s_sessions_list".printf (prefix)) as Gtk.ListBox;
                w.title_label = b.get_object ("%s_title_label".printf (prefix)) as Gtk.Label;
                w.branch_label = b.get_object ("%s_branch_label".printf (prefix)) as Gtk.Label;
                w.status_badge = b.get_object ("%s_status_badge".printf (prefix)) as Gtk.Label;
                w.compare_btn = b.get_object ("%s_compare_btn".printf (prefix)) as Gtk.Button;
                w.merge_btn = b.get_object ("%s_merge_btn".printf (prefix)) as Gtk.Button;
                w.open_wt_btn = b.get_object ("%s_open_wt_btn".printf (prefix)) as Gtk.Button;
                w.header_stop_btn = b.get_object ("%s_stop_btn".printf (prefix)) as Gtk.Button;
                w.log_scroll = b.get_object ("%s_log_scroll".printf (prefix)) as Gtk.ScrolledWindow;
                w.log_box = b.get_object ("%s_log_box".printf (prefix)) as Gtk.Box;
                w.model_drop = b.get_object ("%s_model_drop".printf (prefix)) as Gtk.DropDown;
                w.effort_drop = b.get_object ("%s_effort_drop".printf (prefix)) as Gtk.DropDown;
                w.sandbox_drop = b.get_object ("%s_sandbox_drop".printf (prefix)) as Gtk.DropDown;
                w.prompt_view = b.get_object ("%s_prompt_view".printf (prefix)) as Gtk.TextView;
                w.mic_btn = b.get_object ("%s_mic_btn".printf (prefix)) as Gtk.Button;
                w.steer_btn = b.get_object ("%s_steer_btn".printf (prefix)) as Gtk.Button;
                w.resume_btn = b.get_object ("%s_resume_btn".printf (prefix)) as Gtk.Button;
            }
            return w;
        }

        public static void build_dynamic_pane (
            out Gtk.Widget root_widget,
            out AgentPaneWidgets w
        ) {
            w = new AgentPaneWidgets ();
            var paned = new Gtk.Paned (Gtk.Orientation.HORIZONTAL);
            paned.set_position (300);
            paned.set_vexpand (true);
            paned.set_resize_start_child (false);
            paned.set_shrink_start_child (false);
            paned.set_resize_end_child (true);

            var side = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            side.set_size_request (270, -1);
            side.add_css_class ("sg-sidebar");
            var btn_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            btn_box.set_margin_top (8); btn_box.set_margin_bottom (8);
            btn_box.set_margin_start (8); btn_box.set_margin_end (8);
            w.new_codex_btn = new Gtk.Button.with_label (_("New Codex Conversation"));
            w.new_codex_btn.add_css_class ("sg-primary-btn");
            w.new_claude_btn = new Gtk.Button.with_label (_("New Claude Conversation"));
            btn_box.append (w.new_codex_btn);
            btn_box.append (w.new_claude_btn);
            side.append (btn_box);

            var hdr = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            hdr.add_css_class ("sg-panel-header");
            w.sessions_header_label = new Gtk.Label (_("Sessions"));
            w.sessions_header_label.set_xalign (0);
            w.sessions_header_label.set_hexpand (true);
            w.active_badge_label = new Gtk.Label (_("0 active"));
            w.active_badge_label.add_css_class ("sg-badge-pass");
            hdr.append (w.sessions_header_label);
            hdr.append (w.active_badge_label);
            side.append (hdr);

            var side_scr = new Gtk.ScrolledWindow ();
            side_scr.set_vexpand (true);
            w.sessions_list = new Gtk.ListBox ();
            w.sessions_list.set_selection_mode (Gtk.SelectionMode.SINGLE);
            side_scr.set_child (w.sessions_list);
            side.append (side_scr);
            paned.set_start_child (side);

            var right = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            right.add_css_class ("sg-pane");
            var conv_hdr = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            conv_hdr.add_css_class ("sg-panel-header");
            conv_hdr.add_css_class ("active");
            w.title_label = new Gtk.Label (_("No session selected"));
            w.title_label.set_ellipsize (Pango.EllipsizeMode.END);
            w.branch_label = new Gtk.Label ("");
            w.branch_label.add_css_class ("sg-pill-local");
            w.status_badge = new Gtk.Label (_("Draft"));
            w.status_badge.add_css_class ("sg-pill-remote");
            var sp = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            sp.set_hexpand (true);
            w.compare_btn = new Gtk.Button.with_label (_("Compare"));
            w.merge_btn = new Gtk.Button.with_label (_("Merge Back…"));
            w.open_wt_btn = new Gtk.Button.with_label (_("Open Worktree"));
            w.header_stop_btn = new Gtk.Button.with_label (_("Stop"));
            w.header_stop_btn.add_css_class ("sg-danger-btn");
            conv_hdr.append (w.title_label);
            conv_hdr.append (w.branch_label);
            conv_hdr.append (w.status_badge);
            conv_hdr.append (sp);
            conv_hdr.append (w.compare_btn);
            conv_hdr.append (w.merge_btn);
            conv_hdr.append (w.open_wt_btn);
            conv_hdr.append (w.header_stop_btn);
            right.append (conv_hdr);

            w.log_scroll = new Gtk.ScrolledWindow ();
            w.log_scroll.set_vexpand (true);
            w.log_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
            w.log_box.set_margin_top (12); w.log_box.set_margin_bottom (12);
            w.log_box.set_margin_start (14); w.log_box.set_margin_end (14);
            w.log_scroll.set_child (w.log_box);
            right.append (w.log_scroll);

            right.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
            var comp = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            comp.add_css_class ("sg-pane-recessed");
            var inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            inner.set_margin_top (8); inner.set_margin_bottom (8);
            inner.set_margin_start (10); inner.set_margin_end (10);

            var top_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            w.model_drop = new Gtk.DropDown (new Gtk.StringList ({ "sonnet", "opus", "haiku" }), null);
            w.effort_drop = new Gtk.DropDown (new Gtk.StringList ({ "low", "medium", "high" }), null);
            w.sandbox_drop = new Gtk.DropDown (new Gtk.StringList ({ _("Workspace Write"), _("Read Only"), _("Full Access") }), null);
            top_row.append (new Gtk.Label (_("Model:")));
            top_row.append (w.model_drop);
            top_row.append (new Gtk.Label (_("Effort:")));
            top_row.append (w.effort_drop);
            top_row.append (new Gtk.Label (_("Sandboxing:")));
            top_row.append (w.sandbox_drop);
            inner.append (top_row);

            var bot_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var fr = new Gtk.Frame (null);
            fr.set_hexpand (true);
            var pscr = new Gtk.ScrolledWindow ();
            pscr.set_size_request (-1, 56);
            w.prompt_view = new Gtk.TextView ();
            w.prompt_view.set_wrap_mode (Gtk.WrapMode.WORD_CHAR);
            w.prompt_view.set_left_margin (6);
            w.prompt_view.set_right_margin (6);
            w.prompt_view.set_top_margin (6);
            pscr.set_child (w.prompt_view);
            fr.set_child (pscr);
            w.steer_btn = new Gtk.Button.with_label (_("Steer"));
            w.steer_btn.add_css_class ("sg-primary-btn");
            w.steer_btn.set_valign (Gtk.Align.END);
            w.composer_stop_btn = new Gtk.Button.with_label (_("Stop"));
            w.composer_stop_btn.add_css_class ("sg-danger-btn");
            w.composer_stop_btn.set_valign (Gtk.Align.END);
            w.resume_btn = new Gtk.Button.with_label (_("Resume"));
            w.resume_btn.set_valign (Gtk.Align.END);
            bot_row.append (fr);
            bot_row.append (w.steer_btn);
            bot_row.append (w.composer_stop_btn);
            bot_row.append (w.resume_btn);
            inner.append (bot_row);
            comp.append (inner);
            right.append (comp);
            paned.set_end_child (right);
            root_widget = paned;
        }

        public static AgentPaneWidgets bind (
            Gtk.Window window,
            AgentPaneWidgets w,
            AgentRepoTabViewModel tab
        ) {
            if (w.mic_btn != null) {
                w.mic_btn.set_visible (false);
            }
            setup_dropdown_models (w);

            var win_ref = new WeakWindowRef (window);
            var tab_ref = new WeakObjectRef (tab);
            var w_ref = new WeakObjectRef (w);

            if (w.sessions_header_label != null) {
                tab.bind_property ("header-title", w.sessions_header_label, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (w.active_badge_label != null) {
                tab.bind_property ("active-badge-text", w.active_badge_label, "label", GLib.BindingFlags.SYNC_CREATE);
            }

            if (w.new_claude_btn != null) {
                tab.bind_property ("claude-enabled", w.new_claude_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                tab.bind_property ("new-claude-tooltip", w.new_claude_btn, "tooltip-text", GLib.BindingFlags.SYNC_CREATE);
                w.new_claude_btn.clicked.connect (() => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    if (t != null) {
                        t.create_draft (AgentProviderId.CLAUDE_CODE);
                    }
                });
            }
            if (w.new_codex_btn != null) {
                tab.bind_property ("codex-enabled", w.new_codex_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                tab.bind_property ("new-codex-tooltip", w.new_codex_btn, "tooltip-text", GLib.BindingFlags.SYNC_CREATE);
                w.new_codex_btn.clicked.connect (() => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    if (t != null) {
                        t.create_draft (AgentProviderId.CODEX);
                    }
                });
            }

            if (w.sessions_list != null) {
                w.sessions_list.bind_model (tab.sessions, (item) => {
                    return create_session_row (item as AgentSessionViewModel);
                });
                w.sessions_list.row_selected.connect ((row) => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    if (t == null) {
                        return;
                    }
                    int idx = (row != null) ? row.get_index () : -1;
                    if (idx >= 0 && (uint) idx < t.sessions.get_n_items ()) {
                        t.selected_session = t.sessions.get_item ((uint) idx) as AgentSessionViewModel;
                    }
                });
                attach_list_context_menu (w.sessions_list, window, tab);
            }

            // Load older events when user scrolls to top of transcript
            if (w.log_scroll != null) {
                var va = w.log_scroll.get_vadjustment ();
                if (va != null) {
                    va.value_changed.connect ((adj) => {
                        var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                        if (t != null && t.selected_session != null &&
                            adj.get_value () <= 16.0 &&
                            t.selected_session.has_older_events &&
                            !t.selected_session.loading_older) {
                            t.selected_session.load_older_async.begin ();
                        }
                    });
                }
            }

            // Active session details & log
            var selected_state = new BoundSessionState ();
            var state_ref = new WeakObjectRef (selected_state);
            tab.notify["selected-session"].connect (() => {
                bind_selected_session (
                    win_ref.get_window (),
                    w_ref.get_obj () as AgentPaneWidgets,
                    tab_ref.get_obj () as AgentRepoTabViewModel,
                    state_ref.get_obj () as BoundSessionState
                );
            });
            ((Gtk.Widget) window).destroy.connect (() => {
                var st = state_ref.get_obj () as BoundSessionState;
                if (st != null) {
                    st.unbind ();
                }
            });
            bind_selected_session (window, w, tab, selected_state);

            // Header action buttons
            if (w.open_wt_btn != null) {
                w.open_wt_btn.clicked.connect (() => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    var wn = win_ref.get_window ();
                    if (t != null && t.selected_session != null && wn != null) {
                        open_worktree_folder (wn, t.selected_session);
                    }
                });
            }
            if (w.compare_btn != null) {
                w.compare_btn.clicked.connect (() => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    var wn = win_ref.get_window ();
                    if (t != null && t.selected_session != null && wn != null) {
                        compare_with_base (wn, t.selected_session);
                    }
                });
            }
            if (w.merge_btn != null) {
                w.merge_btn.clicked.connect (() => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    var wn = win_ref.get_window ();
                    if (t != null && t.selected_session != null && wn != null) {
                        merge_session_back (wn, t.selected_session);
                    }
                });
            }
            foreach (var stop_btn in new Gtk.Button?[] { w.header_stop_btn, w.composer_stop_btn }) {
                if (stop_btn != null) {
                    stop_btn.clicked.connect (() => {
                        var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                        if (t != null) {
                            t.stop_selected_async.begin ();
                        }
                    });
                }
            }
            foreach (var send_btn in new Gtk.Button?[] { w.steer_btn, w.resume_btn }) {
                if (send_btn != null) {
                    send_btn.clicked.connect (() => {
                        submit_composer (
                            win_ref.get_window (),
                            w_ref.get_obj () as AgentPaneWidgets,
                            tab_ref.get_obj () as AgentRepoTabViewModel
                        );
                    });
                }
            }
            wire_composer_inputs (w, tab);
            return w;
        }

        public static void install_actions (
            Gtk.Window window,
            GLib.SimpleActionGroup repo_actions,
            GLib.SimpleActionGroup view_actions,
            AgentRepoTabViewModel tab,
            AgentPaneWidgets? w = null
        ) {
            var win_ref = new WeakWindowRef (window);
            var tab_ref = new WeakObjectRef (tab);
            var w_ref = new WeakObjectRef (w);

            var a_codex = new GLib.SimpleAction ("new_codex", null);
            a_codex.activate.connect (() => {
                var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                if (t != null && t.codex_enabled) {
                    t.create_draft (AgentProviderId.CODEX);
                }
            });
            if (repo_actions.lookup_action ("new_codex") == null) {
                repo_actions.add_action (a_codex);
            }

            var a_claude = new GLib.SimpleAction ("new_claude", null);
            a_claude.activate.connect (() => {
                var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                if (t != null && t.claude_enabled) {
                    t.create_draft (AgentProviderId.CLAUDE_CODE);
                }
            });
            if (repo_actions.lookup_action ("new_claude") == null) {
                repo_actions.add_action (a_claude);
            }

            foreach (unowned string act_name in new string[] { "steer", "resume" }) {
                if (view_actions.lookup_action (act_name) == null) {
                    var act = new GLib.SimpleAction (act_name, null);
                    act.activate.connect (() => {
                        submit_composer (
                            win_ref.get_window (),
                            w_ref.get_obj () as AgentPaneWidgets,
                            tab_ref.get_obj () as AgentRepoTabViewModel
                        );
                    });
                    view_actions.add_action (act);
                }
            }

            if (view_actions.lookup_action ("stop") == null) {
                var a_stop = new GLib.SimpleAction ("stop", null);
                a_stop.activate.connect (() => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    if (t != null) {
                        t.stop_selected_async.begin ();
                    }
                });
                view_actions.add_action (a_stop);
            }

            if (view_actions.lookup_action ("expand_tools") == null) {
                var a_exp = new GLib.SimpleAction.stateful ("expand_tools", null, new GLib.Variant.boolean (tab.expand_tools));
                a_exp.activate.connect ((act, param) => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    if (t != null) {
                        bool next = !t.expand_tools;
                        t.expand_tools = next;
                        act.set_state (new GLib.Variant.boolean (next));
                    }
                });
                view_actions.add_action (a_exp);
            }

            if (view_actions.lookup_action ("show_drafts") == null) {
                var a_dr = new GLib.SimpleAction.stateful ("show_drafts", null, new GLib.Variant.boolean (tab.show_drafts));
                a_dr.activate.connect ((act, param) => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    if (t != null) {
                        bool next = !t.show_drafts;
                        t.show_drafts = next;
                        act.set_state (new GLib.Variant.boolean (next));
                    }
                });
                view_actions.add_action (a_dr);
            }

            add_preset_action (view_actions, "prompt_audit", PromptPresetId.AUDIT, win_ref, tab_ref);
            add_preset_action (view_actions, "prompt_diff", PromptPresetId.EXPLAIN_DIFF, win_ref, tab_ref);
            add_preset_action (view_actions, "prompt_tests", PromptPresetId.WRITE_TESTS, win_ref, tab_ref);
            add_preset_action (view_actions, "prompt_commit", PromptPresetId.COMMIT_MESSAGE, win_ref, tab_ref);
        }

        private static void add_preset_action (
            GLib.SimpleActionGroup group,
            string name,
            PromptPresetId preset,
            WeakWindowRef win_ref,
            WeakObjectRef tab_ref
        ) {
            if (group.lookup_action (name) != null) {
                return;
            }
            var act = new GLib.SimpleAction (name, null);
            act.activate.connect (() => {
                run_preset_flow.begin (
                    win_ref.get_window (),
                    tab_ref.get_obj () as AgentRepoTabViewModel,
                    preset
                );
            });
            group.add_action (act);
        }

        public static async void run_preset_flow (
            Gtk.Window? parent,
            AgentRepoTabViewModel? tab,
            PromptPresetId preset
        ) {
            if (tab == null) {
                return;
            }
            var prov = PromptPresets.active_provider (tab.agent_service, tab.settings);
            if (prov == null) {
                yield Confirm.inform (
                    parent,
                    _("AI Provider Disabled"),
                    _("Enable an AI provider in Preferences → AI Integration before running prompt presets.")
                );
                return;
            }
            try {
                PromptPresetPreview preview;
                if (preset == PromptPresetId.COMMIT_MESSAGE) {
                    preview = yield PromptPresets.build_commit_message_preview (tab.repo, tab.settings, null);
                } else if (preset == PromptPresetId.EXPLAIN_DIFF) {
                    preview = yield PromptPresets.build_explain_diff_preview (tab.repo, tab.settings, null);
                } else {
                    preview = PromptPresets.build_worktree_preset (preset);
                }
                if (PromptPresets.needs_preset_consent (tab.settings, preset)) {
                    var res = yield Confirm.ask_with_option (
                        parent,
                        preset.label (),
                        preview.consent_body (),
                        "Don't ask again for this preset",
                        false,
                        "Send",
                        "Cancel"
                    );
                    if (!res.confirmed) {
                        return;
                    }
                    PromptPresets.confirm_preset (tab.settings, preset, res.option_checked);
                }

                if (preset == PromptPresetId.EXPLAIN_DIFF || preset == PromptPresetId.COMMIT_MESSAGE) {
                    string reply = yield tab.agent_service.run_one_shot_async (
                        prov, preview.prompt, tab.repo.info.work_tree ?? tab.repo.info.git_dir, 120, null
                    );
                    var s = tab.agent_service.create_draft_session (tab.repo, prov, null, preset.label ());
                    var vm = new AgentSessionViewModel (s, tab.repo, tab.agent_service);
                    vm.apply_event (new AgentEvent (AgentEventKind.USER_PROMPT, preview.preset.label ()));
                    vm.apply_event (new AgentEvent (AgentEventKind.TEXT_MESSAGE, reply));
                    vm.dispose_vm ();
                    tab.sync_sessions (s.session_id);
                } else {
                    var vm = tab.create_draft (prov);
                    bool launched = yield confirm_session_launch_async (parent, tab, vm, preview.prompt);
                    if (!launched) {
                        yield tab.agent_service.delete_session_async (tab.repo, vm.session, false, false, false);
                        return;
                    }
                    yield tab.send_or_steer_async (vm, preview.prompt);
                }
            } catch (GLib.Error e) {
                yield Confirm.inform (parent, preset.label () + _(" Failed"), e.message);
            }
        }

        private static void setup_dropdown_models (
            AgentPaneWidgets w,
            AgentProviderId provider = AgentProviderId.CLAUDE_CODE
        ) {
            if (w.model_drop != null) {
                string[] models = (provider == AgentProviderId.CODEX)
                    ? new string[] { "o4-mini", "gpt-5.3-codex", "o3" }
                    : new string[] { "sonnet", "opus", "haiku" };
                w.model_drop.set_model (new Gtk.StringList (models));
            }
            if (w.effort_drop != null) {
                string[] efforts = (provider == AgentProviderId.CODEX)
                    ? new string[] { "low", "medium", "high", "xhigh" }
                    : new string[] { "low", "medium", "high", "xhigh", "max" };
                w.effort_drop.set_model (new Gtk.StringList (efforts));
            }
            if (w.sandbox_drop != null && w.sandbox_drop.get_model () == null) {
                w.sandbox_drop.set_model (new Gtk.StringList ({ _("Workspace Write"), _("Read Only"), _("Full Access") }));
            }
        }

        private static void wire_composer_inputs (AgentPaneWidgets w, AgentRepoTabViewModel tab) {
            var tab_ref = new WeakObjectRef (tab);
            var w_ref = new WeakObjectRef (w);
            if (w.model_drop != null) {
                w.model_drop.notify["selected"].connect ((obj, pspec) => {
                    var wg = w_ref.get_obj () as AgentPaneWidgets;
                    if (wg != null && wg.get_data<bool> ("nogit-syncing")) {
                        return;
                    }
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    var d = obj as Gtk.DropDown;
                    if (t != null && t.selected_session != null && d != null) {
                        var item = d.get_selected_item () as Gtk.StringObject;
                        if (item != null) {
                            t.selected_session.composer_model = item.get_string ();
                        }
                    }
                });
            }
            if (w.effort_drop != null) {
                w.effort_drop.notify["selected"].connect ((obj, pspec) => {
                    var wg = w_ref.get_obj () as AgentPaneWidgets;
                    if (wg != null && wg.get_data<bool> ("nogit-syncing")) {
                        return;
                    }
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    var d = obj as Gtk.DropDown;
                    if (t != null && t.selected_session != null && d != null) {
                        t.selected_session.effort_index = (int) d.get_selected ();
                    }
                });
            }
            if (w.sandbox_drop != null) {
                var ctrl_box = w.sandbox_drop.get_parent () as Gtk.Box;
                if (ctrl_box != null) {
                    var sub_cb = new Gtk.CheckButton.with_label (_("Initialise submodules in agent worktree"));
                    sub_cb.set_tooltip_text (_("Run recursive submodule initialisation inside newly created agent worktrees"));
                    tab.bind_property ("init-submodules-on-start", sub_cb, "active",
                                       GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                    tab.bind_property ("has-submodules", sub_cb, "visible", GLib.BindingFlags.SYNC_CREATE);
                    ctrl_box.insert_child_after (sub_cb, w.sandbox_drop);
                    w.init_submodules_check = sub_cb;
                }
                w.sandbox_drop.notify["selected"].connect ((obj, pspec) => {
                    var wg = w_ref.get_obj () as AgentPaneWidgets;
                    if (wg != null && wg.get_data<bool> ("nogit-syncing")) {
                        return;
                    }
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    var d = obj as Gtk.DropDown;
                    if (t != null && t.selected_session != null && d != null) {
                        t.selected_session.sandbox_index = (int) d.get_selected ();
                    }
                });
            }
            if (w.prompt_view != null) {
                var buf = w.prompt_view.get_buffer ();
                buf.changed.connect (() => {
                    var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                    if (t != null && t.selected_session != null) {
                        Gtk.TextIter s;
                        Gtk.TextIter e;
                        buf.get_bounds (out s, out e);
                        string txt = buf.get_text (s, e, false);
                        if (txt != t.selected_session.draft_prompt) {
                            t.selected_session.draft_prompt = txt;
                        }
                    }
                });
            }
        }

        private class BoundSessionState : GLib.Object {
            public AgentSessionViewModel? vm = null;
            public ulong notify_sig = 0;
            public ulong rows_sig = 0;

            public void unbind () {
                if (vm != null) {
                    if (notify_sig != 0) {
                        vm.disconnect (notify_sig);
                        notify_sig = 0;
                    }
                    if (rows_sig != 0) {
                        vm.rows.disconnect (rows_sig);
                        rows_sig = 0;
                    }
                }
                vm = null;
            }
        }

        private static void bind_selected_session (
            Gtk.Window? window,
            AgentPaneWidgets? w,
            AgentRepoTabViewModel? tab,
            BoundSessionState? state
        ) {
            if (w == null || tab == null || state == null) {
                return;
            }
            state.unbind ();
            var svm = tab.selected_session;
            state.vm = svm;

            if (svm == null) {
                if (w.title_label != null) w.title_label.set_label (_("No conversation selected"));
                if (w.branch_label != null) w.branch_label.set_visible (false);
                if (w.status_badge != null) w.status_badge.set_label (_("Idle"));
                if (w.open_wt_btn != null) w.open_wt_btn.set_sensitive (false);
                if (w.compare_btn != null) w.compare_btn.set_visible (false);
                if (w.merge_btn != null) w.merge_btn.set_visible (false);
                if (w.header_stop_btn != null) w.header_stop_btn.set_sensitive (false);
                if (w.steer_btn != null) w.steer_btn.set_sensitive (false);
                if (w.composer_stop_btn != null) w.composer_stop_btn.set_sensitive (false);
                if (w.resume_btn != null) w.resume_btn.set_sensitive (false);
                render_log_rows (w.log_box, w.log_scroll, null);
                return;
            }

            if (w.sessions_list != null) {
                for (uint i = 0; i < tab.sessions.get_n_items (); i++) {
                    if (tab.sessions.get_item (i) == svm) {
                        var row = w.sessions_list.get_row_at_index ((int) i);
                        if (row != null && w.sessions_list.get_selected_row () != row) {
                            w.sessions_list.select_row (row);
                        }
                        break;
                    }
                }
            }

            var w_ref = new WeakObjectRef (w);
            var s_ref = new WeakObjectRef (svm);
            w.set_data<bool> ("nogit-syncing", true);
            setup_dropdown_models (w, svm.session.provider);
            if (w.prompt_view != null) {
                w.prompt_view.get_buffer ().set_text (svm.draft_prompt, -1);
            }
            select_model_in_dropdown (w.model_drop, svm.composer_model);
            if (w.effort_drop != null) {
                var em = w.effort_drop.get_model ();
                uint max_i = (em != null && em.get_n_items () > 0) ? em.get_n_items () - 1 : 0;
                w.effort_drop.set_selected (uint.min ((uint) svm.effort_index, max_i));
            }
            if (w.sandbox_drop != null) w.sandbox_drop.set_selected ((uint) svm.sandbox_index);
            w.set_data<bool> ("nogit-syncing", false);

            state.rows_sig = svm.rows.items_changed.connect ((pos, rem, add) => {
                var wg = w_ref.get_obj () as AgentPaneWidgets;
                var sm = s_ref.get_obj () as AgentSessionViewModel;
                if (wg != null && sm != null) {
                    bool prepended_older = (pos == 1 && rem == 0 && add > 0);
                    render_log_rows (wg.log_box, wg.log_scroll, sm.rows, !prepended_older);
                }
            });
            state.notify_sig = svm.notify.connect ((pspec) => {
                var wg = w_ref.get_obj () as AgentPaneWidgets;
                var sm = s_ref.get_obj () as AgentSessionViewModel;
                if (wg != null && sm != null) {
                    update_session_header (wg, sm);
                }
            });
            update_session_header (w, svm);
            render_log_rows (w.log_box, w.log_scroll, svm.rows);
        }

        private static void update_session_header (AgentPaneWidgets w, AgentSessionViewModel svm) {
            if (w.title_label != null) w.title_label.set_label (svm.title_text);
            if (w.branch_label != null) {
                w.branch_label.set_label (svm.branch_text);
                w.branch_label.set_visible (svm.branch_text != "");
            }
            if (w.status_badge != null) {
                w.status_badge.set_label (svm.status_badge_text);
                foreach (string cls in new string[] { "sg-badge-pass", "sg-badge-ahead", "sg-pill-remote", "sg-pill-local", "sg-danger-btn" }) {
                    w.status_badge.remove_css_class (cls);
                }
                w.status_badge.add_css_class (svm.status_style_class);
            }
            if (w.open_wt_btn != null) w.open_wt_btn.set_sensitive (svm.can_open_worktree);
            if (w.compare_btn != null) w.compare_btn.set_visible (svm.can_compare_or_merge);
            if (w.merge_btn != null) w.merge_btn.set_visible (svm.can_compare_or_merge);
            if (w.header_stop_btn != null) w.header_stop_btn.set_sensitive (svm.can_stop);
            if (w.steer_btn != null) {
                w.steer_btn.set_sensitive (!svm.worktree_missing);
                w.steer_btn.set_label (svm.is_running ? _("Steer") : _("Send"));
            }
            if (w.composer_stop_btn != null) w.composer_stop_btn.set_sensitive (svm.can_stop);
            if (w.resume_btn != null) w.resume_btn.set_sensitive (svm.can_resume);
        }

        private static void select_model_in_dropdown (Gtk.DropDown? drop, string model_name) {
            if (drop == null) {
                return;
            }
            var lm = drop.get_model ();
            if (lm == null) {
                return;
            }
            for (uint i = 0; i < lm.get_n_items (); i++) {
                var item = lm.get_item (i) as Gtk.StringObject;
                if (item != null && item.get_string () == model_name) {
                    drop.set_selected (i);
                    return;
                }
            }
        }

        private static void submit_composer (
            Gtk.Window? window,
            AgentPaneWidgets? w,
            AgentRepoTabViewModel? tab
        ) {
            if (w == null || tab == null || w.prompt_view == null) {
                return;
            }
            Gtk.TextIter s;
            Gtk.TextIter e;
            var buf = w.prompt_view.get_buffer ();
            buf.get_bounds (out s, out e);
            string prompt = buf.get_text (s, e, false).strip ();
            if (prompt == "") {
                return;
            }
            if (tab.selected_session == null) {
                AgentProviderId prov = tab.codex_enabled ? AgentProviderId.CODEX : AgentProviderId.CLAUDE_CODE;
                tab.create_draft (prov);
            }
            var svm = tab.selected_session;
            if (svm == null) {
                return;
            }
            submit_composer_async.begin (window, w, tab, svm, prompt);
        }

        public static async bool confirm_session_launch_async (
            Gtk.Window? window,
            AgentRepoTabViewModel tab,
            AgentSessionViewModel svm,
            string prompt
        ) {
            if (!tab.agent_service.is_provider_allowed (svm.session.provider)) {
                yield Confirm.inform (
                    window,
                    _("AI Provider Disabled"),
                    _("Enable this provider in Preferences → AI Integration before starting a session.")
                );
                return false;
            }
            AgentSandboxMode sb = AgentSessionViewModel.sandbox_from_index (svm.sandbox_index);
            if (sb == AgentSandboxMode.FULL_ACCESS) {
                bool ok = yield Confirm.ask (
                    window,
                    _("Allow Full Access Sandbox?"),
                    _("Full Access grants the agent unrestricted filesystem and shell execution in this worktree without tool prompts."),
                    _("Run with Full Access"),
                    _("Cancel")
                );
                if (!ok) {
                    return false;
                }
            }
            if (tab.needs_first_session_consent ()) {
                string preview = tab.build_launch_preview (svm, prompt);
                var res = yield Confirm.ask_with_option (
                    window,
                    "Start First Agent Session?",
                    preview,
                    "Don't ask again",
                    false,
                    "Start Session",
                    "Cancel"
                );
                if (!res.confirmed) {
                    return false;
                }
                tab.mark_first_session_confirmed (res.option_checked);
            }
            return true;
        }

        private static async void submit_composer_async (
            Gtk.Window? window,
            AgentPaneWidgets w,
            AgentRepoTabViewModel tab,
            AgentSessionViewModel svm,
            string prompt
        ) {
            if (!(yield confirm_session_launch_async (window, tab, svm, prompt))) {
                return;
            }
            if (w.prompt_view != null) {
                w.prompt_view.get_buffer ().set_text ("", 0);
            }
            try {
                yield tab.send_or_steer_async (svm, prompt);
            } catch (GLib.Error e) {
                yield Confirm.inform (window, _("Agent Error"), e.message);
            }
        }

        public static Gtk.ListBoxRow create_session_row (AgentSessionViewModel? svm) {
            var row = new Gtk.ListBoxRow ();
            if (svm == null) {
                return row;
            }
            var vbox = new Gtk.Box (Gtk.Orientation.VERTICAL, 3);
            var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var title = new Gtk.Label (svm.title_text);
            title.set_xalign (0);
            title.set_hexpand (true);
            title.set_ellipsize (Pango.EllipsizeMode.END);
            var badge = new Gtk.Label (svm.status_badge_text);
            badge.add_css_class (svm.status_style_class);
            top.append (title);
            top.append (badge);

            var sub = new Gtk.Label (svm.subtitle_text);
            sub.set_xalign (0);
            sub.set_ellipsize (Pango.EllipsizeMode.END);
            sub.add_css_class ("sg-muted");
            vbox.append (top);
            vbox.append (sub);
            row.set_child (vbox);

            svm.bind_property ("title-text", title, "label", GLib.BindingFlags.SYNC_CREATE);
            svm.bind_property ("status-badge-text", badge, "label", GLib.BindingFlags.SYNC_CREATE);
            svm.bind_property ("subtitle-text", sub, "label", GLib.BindingFlags.SYNC_CREATE);
            return row;
        }

        private static void attach_list_context_menu (
            Gtk.ListBox list,
            Gtk.Window window,
            AgentRepoTabViewModel tab
        ) {
            var win_ref = new WeakWindowRef (window);
            var tab_ref = new WeakObjectRef (tab);

            var menu = new GLib.Menu ();
            menu.append ("Open Worktree", "session.open_wt");
            menu.append ("Compare with Base", "session.compare");
            menu.append ("Merge Back…", "session.merge");
            menu.append ("Rename…", "session.rename");
            menu.append ("Delete…", "session.delete");

            var grp = new GLib.SimpleActionGroup ();
            var a_wt = new GLib.SimpleAction ("open_wt", null);
            a_wt.activate.connect (() => {
                var w = win_ref.get_window ();
                var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                if (w != null && t != null && t.selected_session != null) {
                    open_worktree_folder (w, t.selected_session);
                }
            });
            var a_cmp = new GLib.SimpleAction ("compare", null);
            a_cmp.activate.connect (() => {
                var w = win_ref.get_window ();
                var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                if (w != null && t != null && t.selected_session != null) {
                    compare_with_base (w, t.selected_session);
                }
            });
            var a_mrg = new GLib.SimpleAction ("merge", null);
            a_mrg.activate.connect (() => {
                var w = win_ref.get_window ();
                var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                if (w != null && t != null && t.selected_session != null) {
                    merge_session_back (w, t.selected_session);
                }
            });
            var a_ren = new GLib.SimpleAction ("rename", null);
            a_ren.activate.connect (() => {
                var w = win_ref.get_window ();
                var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                if (t != null && t.selected_session != null) {
                    rename_session_flow.begin (w, t.selected_session);
                }
            });
            var a_del = new GLib.SimpleAction ("delete", null);
            a_del.activate.connect (() => {
                var w = win_ref.get_window ();
                var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                if (t != null && t.selected_session != null) {
                    delete_session_flow.begin (w, t, t.selected_session);
                }
            });
            grp.add_action (a_wt);
            grp.add_action (a_cmp);
            grp.add_action (a_mrg);
            grp.add_action (a_ren);
            grp.add_action (a_del);
            list.insert_action_group ("session", grp);

            ContextMenu.attach_to_listbox (list, menu);
        }

        private static async void rename_session_flow (Gtk.Window? window, AgentSessionViewModel? svm) {
            if (svm == null) {
                return;
            }
            var ivm = new InputDialogViewModel ("Rename Conversation", "Title:", svm.title_text, "Rename");
            ivm.allow_empty_entry = false;
            bool ok = yield InputDialogView.ask (window, ivm);
            if (ok) {
                svm.rename (ivm.value);
            }
        }

        public static async void delete_session_flow (
            Gtk.Window? window,
            AgentRepoTabViewModel? tab,
            AgentSessionViewModel? svm
        ) {
            if (tab == null || svm == null) {
                return;
            }
            var safety = yield tab.agent_service.check_delete_safety_async (tab.repo, svm.session);
            var details = new GLib.StringBuilder ();
            if (safety.dirty_files.size > 0) {
                details.append_printf (
                    "The worktree has %d uncommitted file%s (%s). ",
                    safety.dirty_files.size,
                    safety.dirty_files.size == 1 ? "" : "s",
                    string.joinv (", ", safety.dirty_files.to_array ())
                );
            }
            if (safety.unmerged_commits.size > 0) {
                details.append_printf (
                    "Branch %s has %d commit%s not in %s.",
                    svm.branch_text,
                    safety.unmerged_commits.size,
                    safety.unmerged_commits.size == 1 ? "" : "s",
                    svm.session.base_branch ?? "base"
                );
            }
            if (details.len == 0) {
                details.append ("Remove session transcript and temporary agent branch?");
            }

            int choice = yield Confirm.choose (
                window,
                _("Delete session '%s'?").printf (svm.title_text),
                details.str,
                { "Cancel", "Delete Session, Keep Branch", "Delete Everything…" },
                1,
                0
            );
            if (choice == 0) {
                return;
            }
            bool keep_branch = (choice == 1);
            bool delete_everything = (choice == 2);
            if (keep_branch && safety.dirty_files.size > 0) {
                yield Confirm.inform (
                    window,
                    _("Worktree Has Uncommitted Changes"),
                    _("Commit or stash the uncommitted changes in this worktree before deleting the session with Keep Branch, or choose Delete Everything to discard them.")
                );
                return;
            }
            bool force = false;
            if (delete_everything && safety.needs_force) {
                var second = new GLib.StringBuilder ();
                second.append ("Permanently discard these uncommitted/unmerged changes?\n");
                foreach (string f in safety.dirty_files) {
                    second.append_printf ("• Modified: %s\n", f);
                }
                foreach (string c in safety.unmerged_commits) {
                    second.append_printf ("• Unmerged: %s\n", c);
                }
                bool confirmed_force = yield Confirm.ask (
                    window,
                    _("Force Delete Worktree and Unmerged Branch?"),
                    second.str,
                    _("Delete Everything"),
                    _("Cancel")
                );
                if (!confirmed_force) {
                    return;
                }
                force = true;
            }
            try {
                yield tab.agent_service.delete_session_async (tab.repo, svm.session, true, delete_everything, force);
            } catch (GLib.Error e) {
                yield Confirm.inform (window, _("Delete Session Failed"), e.message);
            }
        }

        private static void open_worktree_folder (Gtk.Window window, AgentSessionViewModel svm) {
            if (svm.session.worktree_path == null || svm.session.worktree_path == "") {
                return;
            }
            var launcher = new Gtk.FileLauncher (GLib.File.new_for_path (svm.session.worktree_path));
            launcher.launch.begin (window, null, (o, r) => {
                try {
                    launcher.launch.end (r);
                } catch (GLib.Error e) {
                }
            });
        }

        private static void compare_with_base (Gtk.Window window, AgentSessionViewModel svm) {
            var log_win = View.open_from (window, "log_window", false);
            var lv = (log_win != null) ? (View.for_window (log_win) as MainWindowView) : null;
            if (lv == null || lv.graph_vm == null || lv.branches_vm == null) {
                return;
            }
            string? keep_a = svm.session.base_branch;
            string? keep_b = svm.session.branch_name;
            Oid? target_oid = null;
            // Only the two branches being compared; the Branches panel's boxes show the same.
            var keep = new Gee.ArrayList<Ref> ();
            var local = lv.branches_vm.local_branches;
            for (uint i = 0; i < local.get_n_items (); i++) {
                var r = local.get_item (i) as BranchRow;
                if (r != null) {
                    if (r.name == keep_b) {
                        target_oid = r.git_ref.target;
                    }
                    if (r.name == keep_a || r.name == keep_b) {
                        keep.add (r.git_ref);
                    }
                }
            }
            lv.branches_vm.graph_filter.show_only (keep);
            if (target_oid != null) {
                lv.graph_vm.select_oid (target_oid);
            }
        }

        private static void merge_session_back (Gtk.Window window, AgentSessionViewModel svm) {
            var v = View.for_window (window);
            if (v == null || v.context == null) {
                return;
            }
            var ctx = v.context.for_mrc (MergeRebaseCherryPickViewModel.MODE_MERGE, null);
            var win = View.open_from_context (window, "merge_rebase_cherrypick", true, true, ctx);
            var wv = (win != null) ? (View.for_window (win) as WorkflowDialogView) : null;
            if (wv != null && wv.mrc_vm != null && svm.session.branch_name != null) {
                wv.mrc_vm.selected_source = svm.session.branch_name;
            }
        }

        private static void render_log_rows (
            Gtk.Box? box,
            Gtk.ScrolledWindow? scroll,
            GLib.ListStore? rows,
            bool allow_sticky = true
        ) {
            if (box == null) {
                return;
            }
            bool sticky = allow_sticky;
            if (sticky && scroll != null) {
                var vadj = scroll.get_vadjustment ();
                sticky = (vadj.get_value () + vadj.get_page_size () >= vadj.get_upper () - 24.0);
            }
            Gtk.Widget? child = box.get_first_child ();
            while (child != null) {
                var next = child.get_next_sibling ();
                box.remove (child);
                child = next;
            }
            if (rows == null) {
                return;
            }
            for (uint i = 0; i < rows.get_n_items (); i++) {
                var row = rows.get_item (i) as AgentRow;
                if (row != null) {
                    box.append (create_row_widget (row));
                }
            }
            if (sticky && scroll != null) {
                var scr_ref = new WeakObjectRef (scroll);
                GLib.Idle.add (() => {
                    var sc = scr_ref.get_obj () as Gtk.ScrolledWindow;
                    if (sc != null) {
                        var va = sc.get_vadjustment ();
                        va.set_value (double.max (0.0, va.get_upper () - va.get_page_size ()));
                    }
                    return GLib.Source.REMOVE;
                });
            }
        }

        private static Gtk.Widget create_row_widget (AgentRow row) {
            switch (row.kind) {
                case AgentRowKind.LAUNCH_PARAMS: {
                    var exp = new Gtk.Expander (row.title);
                    exp.set_expanded (row.expanded);
                    var lbl = new Gtk.Label (row.body);
                    lbl.set_wrap (true); lbl.set_xalign (0);
                    lbl.set_margin_top (6); lbl.set_margin_bottom (6); lbl.set_margin_start (8);
                    lbl.add_css_class ("sg-secondary");
                    exp.set_child (lbl);
                    return exp;
                }
                case AgentRowKind.BASH_GROUP:
                case AgentRowKind.TOOL_GROUP:
                case AgentRowKind.RAW: {
                    var exp = new Gtk.Expander (null);
                    exp.set_expanded (row.expanded);
                    var lbox = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                    lbox.append (new Gtk.Label (row.title));
                    if (row.count > 1 || row.kind != AgentRowKind.RAW) {
                        var pill = new Gtk.Label ("%d".printf (row.count));
                        pill.add_css_class ("sg-pill-remote");
                        lbox.append (pill);
                    }
                    exp.set_label_widget (lbox);
                    var body = new Gtk.Label (row.body);
                    body.set_wrap (true); body.set_xalign (0); body.set_selectable (true);
                    body.set_margin_top (6); body.set_margin_bottom (6); body.set_margin_start (8);
                    exp.set_child (body);
                    return exp;
                }
                case AgentRowKind.THINKING: {
                    var exp = new Gtk.Expander ("Reasoning");
                    exp.set_expanded (false);
                    var lbl = new Gtk.Label (row.body);
                    lbl.set_wrap (true); lbl.set_xalign (0);
                    lbl.add_css_class ("sg-muted");
                    exp.set_child (lbl);
                    return exp;
                }
                default: {
                    var card = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
                    card.add_css_class ("sg-card");
                    var h = new Gtk.Label (row.title);
                    h.set_xalign (0);
                    if (row.is_error) {
                        h.add_css_class ("sg-danger-text");
                    }
                    var body = new Gtk.Label (null);
                    body.set_markup (AgentSessionViewModel.format_simple_markdown_pango (row.body));
                    body.set_wrap (true); body.set_xalign (0); body.set_selectable (true);
                    if (row.kind != AgentRowKind.USER_MESSAGE) {
                        body.add_css_class ("sg-secondary");
                    }
                    card.append (h);
                    card.append (body);
                    if (row.tokens_summary != "") {
                        var meta = new Gtk.Label (row.tokens_summary);
                        meta.set_xalign (0);
                        meta.add_css_class ("sg-muted");
                        card.append (meta);
                    }
                    return card;
                }
            }
        }
    }
}
