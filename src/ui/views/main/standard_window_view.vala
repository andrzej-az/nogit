using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Standard window: History, Local Files and Agents modes, each with its own dock workspace.
     * Stage 4.7: History and Local Files are bound to view models over the window's repository
     * session (read-only); Agents still shows sample sessions (agent integration is later work).
     */
    public class StandardWindowView : View {
        protected override bool owns_title { get { return true; } }

        public StandardWindowViewModel? window_vm { get; private set; }
        public BranchesPanelViewModel? branches_vm { get; private set; }
        public ReflogListViewModel? reflog_vm { get; private set; }
        public GraphPanelViewModel? graph_vm { get; private set; }
        public CommitDetailsViewModel? details_vm { get; private set; }
        public FilesPanelViewModel? files_vm { get; private set; }
        public ChangesPanelViewModel? history_changes_vm { get; private set; }
        public WorkingTreeViewModel? working_tree_vm { get; private set; }
        public ChangesPanelViewModel? local_changes_vm { get; private set; }
        public JournalPanelViewModel? journal_vm { get; private set; }
        public CommitBoxViewModel? commit_box_vm { get; private set; }
        public OperationBannerViewModel? banner_vm { get; private set; }
        public SubmoduleSyncBannerViewModel? sync_banner_vm { get; private set; }
        public AgentRepoTabViewModel? agents_tab_vm { get; private set; }
        public RepositorySwitcherViewModel? repo_switcher_vm { get; private set; }
        private AgentPaneWidgets? bound_agent_pane = null;

        protected override void configure () {
            var session = context.session;
            var settings = context.services.settings;
            repo_switcher_vm = new RepositorySwitcherViewModel (context.services, session);
            RepoSwitcher.attach (builder, window, repo_switcher_vm);
            window_vm = new StandardWindowViewModel (session);
            branches_vm = new BranchesPanelViewModel (session);
            reflog_vm = new ReflogListViewModel (session);
            graph_vm = new GraphPanelViewModel (session, settings);
            details_vm = new CommitDetailsViewModel (session);
            files_vm = new FilesPanelViewModel ();
            history_changes_vm = new ChangesPanelViewModel (session, settings);
            working_tree_vm = new WorkingTreeViewModel (session);
            local_changes_vm = new ChangesPanelViewModel (session, settings);
            journal_vm = new JournalPanelViewModel (session);
            commit_box_vm = new CommitBoxViewModel (session, settings);
            banner_vm = new OperationBannerViewModel (session);
            sync_banner_vm = new SubmoduleSyncBannerViewModel (session, settings);
            agents_tab_vm = new AgentRepoTabViewModel (session, context.services.agents, settings);

            bind_header (builder, window_vm, working_tree_vm);
            bind_history (builder, branches_vm, reflog_vm, graph_vm, details_vm, files_vm, history_changes_vm);
            bind_local_files (builder, window, window_vm, working_tree_vm, local_changes_vm, journal_vm, commit_box_vm);
            var mode_stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            install_tools (window, repo_actions, mode_stack, files_vm, working_tree_vm);
            WorkingTreeActions.install (window, repo_actions, working_tree_vm, session.operations,
                                        mode_stack, "page_local_files");
            BranchActions.install (window, repo_actions, session, branches_vm, graph_vm, mode_stack);
            TagAndStashActions.install (window, repo_actions, session, branches_vm, graph_vm, mode_stack);
            HistoryActions.install (window, repo_actions, view_actions, session, settings, window_vm, graph_vm, mode_stack, commit_box_vm);
            RemoteActions.install (window, repo_actions, session, settings);
            SubmoduleActions.install (window, repo_actions, context.services, session);
            OperationBanner.attach_before (
                mode_stack,
                window,
                banner_vm,
                builder.get_object ("standard_abort_btn") as Gtk.Button
            );
            SubmoduleSyncBanner.attach_before (
                mode_stack,
                window,
                sync_banner_vm,
                context.services
            );
            CommitGraphOfferBanner.attach_before (
                mode_stack,
                window,
                session,
                graph_vm
            );
            NetworkStatusBar.attach_after (builder.get_object ("standard_status_label") as Gtk.Widget, window_vm);
            if (session.operations != null) {
                OperationFeedback.attach (window, session.operations);
            }

            var hist_ctx = new PanelContext (
                builder,
                window,
                Docking.STANDARD_HISTORY_PROFILE.id_prefix,
                screen_id,
                context,
                repo_actions,
                view_actions
            );
            hist_ctx.details_vm = details_vm;

            var dir = session.info.work_tree ?? session.info.git_dir;
            bound_agent_pane = configure_standard_window (
                builder, window, repo_actions, view_actions, agents_tab_vm, spec.mode_page, dir.get_basename () ?? "",
                hist_ctx
            );
            // After configure: the dock setup renames the changes toolbar titles.
            DiffPanes.bind_toolbar (history_changes_vm,
                                    builder.get_object ("std_history_changes_title_label") as Gtk.Label,
                                    builder.get_object ("standard_diff_mode_unified") as Gtk.ToggleButton,
                                    builder.get_object ("standard_diff_mode_side") as Gtk.ToggleButton,
                                    builder.get_object ("standard_diff_ignore_ws") as Gtk.ToggleButton,
                                    builder.get_object ("standard_diff_prev_btn") as Gtk.Button,
                                    builder.get_object ("standard_diff_next_btn") as Gtk.Button);
            DiffPanes.bind_toolbar (local_changes_vm,
                                    builder.get_object ("std_local_changes_title_label") as Gtk.Label,
                                    builder.get_object ("standard_local_diff_unified") as Gtk.ToggleButton,
                                    builder.get_object ("standard_local_diff_side") as Gtk.ToggleButton,
                                    builder.get_object ("standard_local_diff_ignore_ws") as Gtk.ToggleButton,
                                    null, null);
            var local_left = builder.get_object ("standard_local_diff_left") as Gtk.TextView;
            if (local_left != null) {
                DiffPanes.bind_patch_toolbar (
                    window,
                    local_left,
                    local_changes_vm,
                    builder.get_object ("std_local_hunk_stage_btn") as Gtk.Button,
                    builder.get_object ("std_local_hunk_unstage_btn") as Gtk.Button,
                    builder.get_object ("std_local_hunk_discard_btn") as Gtk.Button
                );
            }
        }

        protected override void cleanup () {
            bound_agent_pane = null;
            ViewModel?[] vms = { window_vm, branches_vm, reflog_vm, graph_vm, details_vm, files_vm,
                                 history_changes_vm, working_tree_vm, local_changes_vm, journal_vm,
                                 commit_box_vm, banner_vm, sync_banner_vm, agents_tab_vm, repo_switcher_vm };
            repo_switcher_vm = null;
            foreach (var vm in vms) {
                if (vm != null) {
                    vm.dispose_vm ();
                }
            }
            window_vm = null;
            branches_vm = null;
            reflog_vm = null;
            graph_vm = null;
            details_vm = null;
            files_vm = null;
            history_changes_vm = null;
            working_tree_vm = null;
            local_changes_vm = null;
            journal_vm = null;
            commit_box_vm = null;
            banner_vm = null;
            agents_tab_vm = null;
        }

        /* Tool windows open for the selected file of the visible mode (History: commit file, Local Files: working file). */
        private static void install_tools (Gtk.Window window, GLib.SimpleActionGroup group, Gtk.Stack? stack,
                                           FilesPanelViewModel files, WorkingTreeViewModel wt) {
            var stack_ref = new WeakObjectRef (stack);
            var f_ref = new WeakObjectRef (files);
            var wt_ref = new WeakObjectRef (wt);
            ToolActions.install (window, group, () => {
                var st = stack_ref.get_obj () as Gtk.Stack;
                string page = st != null ? (st.get_visible_child_name () ?? "") : "";
                if (page == "page_local_files") {
                    var w = wt_ref.get_obj () as WorkingTreeViewModel;
                    return (w != null && w.selected != null) ? new FileTarget.from_working_row (w.selected) : null;
                }
                var f = f_ref.get_obj () as FilesPanelViewModel;
                if (page == "page_history" && f != null && f.selected != null) {
                    if (f.selected.working_row != null) {
                        return new FileTarget.from_working_row (f.selected.working_row);
                    }
                    if (f.commit_oid != null) {
                        return new FileTarget.from_file_row (f.commit_oid, f.selected);
                    }
                }
                return null;
            });
        }

        // ---- header and status bar ---------------------------------------------------------------

        private static void bind_header (Gtk.Builder builder, StandardWindowViewModel vm, WorkingTreeViewModel wt) {
            bind_label (builder, "standard_head_pill", vm, "head-pill-text", false);
            bind_label (builder, "standard_head_ahead_behind", vm, "ahead-behind", true);
            bind_label (builder, "std_history_push_badge", vm, "push-count-text", true);
            bind_label (builder, "std_local_push_badge", vm, "push-count-text", true);
            bind_label (builder, "standard_status_right_label", vm, "status-text", false);
            bind_label (builder, "std_local_commit_branch_label", vm, "commit-branch", false);
            // Status bar: "Ready · History mode" (activity of the repository, visible mode).
            var status = builder.get_object ("standard_status_label") as Gtk.Label;
            var stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            if (status != null && stack != null) {
                var status_ref = new WeakObjectRef (status);
                var stack_ref = new WeakObjectRef (stack);
                var vm_ref = new WeakObjectRef (vm);
                vm.notify["activity-text"].connect (() => {
                    update_status_label (status_ref, stack_ref, vm_ref);
                });
                stack.notify["visible-child-name"].connect (() => {
                    update_status_label (status_ref, stack_ref, vm_ref);
                });
                update_status_label (status_ref, stack_ref, vm_ref);
            }
            var badge = builder.get_object ("standard_mode_local_files_badge") as Gtk.Label;
            if (badge != null) {
                wt.bind_property ("changed-count", badge, "label", GLib.BindingFlags.SYNC_CREATE, uint_to_text);
                wt.bind_property ("changed-count", badge, "visible", GLib.BindingFlags.SYNC_CREATE, uint_to_visible);
            }
        }

        private static void update_status_label (WeakObjectRef status_ref, WeakObjectRef stack_ref, WeakObjectRef vm_ref) {
            var label = status_ref.get_obj () as Gtk.Label;
            var stack = stack_ref.get_obj () as Gtk.Stack;
            var vm = vm_ref.get_obj () as StandardWindowViewModel;
            if (label == null || stack == null || vm == null) {
                return;
            }
            string mode;
            switch (stack.get_visible_child_name () ?? "") {
                case "page_local_files": mode = _("Local Files"); break;
                case "page_agents": mode = _("Agents"); break;
                default: mode = _("History"); break;
            }
            /* TRANSLATORS: First %s is status activity (e.g. "Ready"), second %s is the active mode name. */
            label.set_text (_("%s · %s mode").printf (vm.activity_text, mode));
        }

        /* Label text from a string property; `hide_empty` also hides the label while the text is "". */
        private static void bind_label (Gtk.Builder builder, string id, GLib.Object source, string property, bool hide_empty) {
            var label = builder.get_object (id) as Gtk.Label;
            if (label == null) {
                return;
            }
            source.bind_property (property, label, "label", GLib.BindingFlags.SYNC_CREATE);
            if (hide_empty) {
                source.bind_property (property, label, "visible", GLib.BindingFlags.SYNC_CREATE, text_to_visible);
            }
        }

        private static bool text_to_visible (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            unowned string? text = src.get_string ();
            dst.set_boolean (text != null && text != "");
            return true;
        }

        private static bool uint_to_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            dst.set_string (src.get_uint ().to_string ());
            return true;
        }

        private static bool uint_to_visible (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            dst.set_boolean (src.get_uint () > 0);
            return true;
        }

        // ---- History mode ------------------------------------------------------------------------

        private static void bind_history (Gtk.Builder builder, BranchesPanelViewModel branches,
                                          ReflogListViewModel reflog, GraphPanelViewModel graph,
                                          CommitDetailsViewModel details, FilesPanelViewModel files,
                                          ChangesPanelViewModel changes) {
            PanelRows.bind_local_branches (builder.get_object ("standard_history_branches_list") as Gtk.ListView,
                                           branches, false);
            PanelRows.bind_all_refs (builder.get_object ("standard_history_all_refs_list") as Gtk.ListView, branches);
            PanelRows.bind_stashes (builder.get_object ("standard_history_stashes_list") as Gtk.ListView, branches);
            PanelRows.bind_reflog (builder.get_object ("standard_history_reflog_list") as Gtk.ListView, reflog);
            PanelRows.bind_recyclable_tips (builder.get_object ("standard_history_recyclable_list") as Gtk.ListView, reflog);
            var reflog_all_btn = builder.get_object ("standard_reflog_show_all_btn") as Gtk.Button;
            if (reflog_all_btn != null) {
                var btn_ref = new WeakObjectRef (reflog_all_btn);
                reflog_all_btn.clicked.connect (() => {
                    var b = btn_ref.get_obj () as Gtk.Widget;
                    if (b != null) {
                        b.activate_action_variant ("repo.show_reflog", new GLib.Variant.string ("HEAD"));
                    }
                });
            }

            var canvas = builder.get_object ("standard_graph_canvas") as Gtk.DrawingArea;
            if (canvas != null) {
                GraphCanvas.attach (canvas, graph);
            }
            GraphCanvas.bind_toolbar (builder.get_object ("standard_graph_filter_entry") as Gtk.SearchEntry, null, graph);

            CommitPanels.bind (graph, details, files, changes,
                               null,
                               builder.get_object ("standard_history_files_list") as Gtk.ListView,
                               null, false, null,
                               builder.get_object ("standard_history_files_hidden_label") as Gtk.Label);
            var count = builder.get_object ("std_history_files_count_label") as Gtk.Label;
            if (count != null) {
                files.bind_property ("total-count", count, "label", GLib.BindingFlags.SYNC_CREATE, files_count_text);
            }

            var left = builder.get_object ("standard_diff_left") as Gtk.TextView;
            var right = builder.get_object ("standard_diff_right") as Gtk.TextView;
            if (left != null && right != null) {
                DiffPanes.attach (left, right, builder.get_object ("standard_diff_ribbon") as Gtk.DrawingArea, changes, false);
            }
            // The title already carries the file state ("path (Modified)").
            var state = builder.get_object ("std_history_changes_state_label") as Gtk.Widget;
            if (state != null) {
                state.set_visible (false);
            }
            bind_label (builder, "std_history_changes_stats_label", changes, "stats-text", true);
        }

        private static bool files_count_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            uint n = src.get_uint ();
            dst.set_string (ngettext ("%u file", "%u files", n).printf (n));
            return true;
        }

        // ---- Local Files mode --------------------------------------------------------------------

        private static void bind_local_files (Gtk.Builder builder, Gtk.Window window,
                                              StandardWindowViewModel window_vm,
                                              WorkingTreeViewModel wt, ChangesPanelViewModel changes,
                                              JournalPanelViewModel journal, CommitBoxViewModel commit_box) {
            StatusLists.bind_directories (builder.get_object ("standard_local_dirs_list") as Gtk.ListBox, wt);
            StatusLists.bind (builder.get_object ("standard_local_files_list") as Gtk.ListView,
                              builder.get_object ("standard_local_staged_list") as Gtk.ListView,
                              builder.get_object ("standard_local_file_filter") as Gtk.SearchEntry,
                              wt, changes,
                              builder.get_object ("standard_files_context_menu") as GLib.MenuModel);
            var count = builder.get_object ("std_local_files_count_label") as Gtk.Label;
            if (count != null) {
                var count_ref = new WeakObjectRef (count);
                var wt_ref = new WeakObjectRef (wt);
                GLib.ListModel[] models = { wt.unstaged, wt.staged };
                foreach (var m in models) {
                    m.items_changed.connect (() => {
                        update_local_count (count_ref.get_obj () as Gtk.Label, wt_ref.get_obj () as WorkingTreeViewModel);
                    });
                }
                update_local_count (count, wt);
            }

            CommitBoxBinder.bind (
                builder,
                window,
                commit_box,
                "standard_local_commit_text",
                "std_local_commit_amend_check",
                "std_local_commit_btn",
                "std_local_commit_status_box",
                "std_local_commit_status_label",
                "std_local_commit_settings_btn"
            );
            var push_chk = builder.get_object ("std_local_commit_push_check") as Gtk.CheckButton;
            if (push_chk != null) {
                commit_box.bind_property (
                    "push-after-commit", push_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            var std_win_ref = new WeakWindowRef (window);
            commit_box.commit_and_push_requested.connect ((src, oid) => {
                RemoteActions.trigger_push_after_commit (
                    std_win_ref.get_window (), src.session, oid
                );
            });
            var mini = builder.get_object ("standard_mini_graph") as Gtk.DrawingArea;
            if (mini != null) {
                JournalCanvas.attach (mini, journal);
            }

            var left = builder.get_object ("standard_local_diff_left") as Gtk.TextView;
            var right = builder.get_object ("standard_local_diff_right") as Gtk.TextView;
            if (left != null && right != null) {
                DiffPanes.attach (left, right, builder.get_object ("standard_local_diff_ribbon") as Gtk.DrawingArea, changes);
            }
            // The title already says which sides are compared.
            var kind = builder.get_object ("std_local_changes_kind_label") as Gtk.Widget;
            if (kind != null) {
                kind.set_visible (false);
            }
        }

        private static void update_local_count (Gtk.Label? label, WorkingTreeViewModel? wt) {
            if (label != null && wt != null) {
                uint unstaged = wt.unstaged.get_n_items () + wt.unstaged_hidden;
                uint staged = wt.staged.get_n_items () + wt.staged_hidden;
                /* TRANSLATORS: counts of unstaged and staged files in the status bar. */
                string text = _("%u Working Tree · %u Staged").printf (unstaged, staged);
                label.set_label (wt.hidden_text != "" ? "%s — %s".printf (text, wt.hidden_text) : text);
            }
        }

        internal static AgentPaneWidgets? configure_standard_window (
            Gtk.Builder builder,
            Gtk.Window window,
            GLib.SimpleActionGroup repo_actions,
            GLib.SimpleActionGroup view_actions,
            AgentRepoTabViewModel? agents_tab,
            string? mode_page,
            string repo_name,
            PanelContext? hist_ctx = null
        ) {
            AgentPaneWidgets? bound_pane = null;
            if (agents_tab != null) {
                bound_pane = AgentPaneBinder.widgets_from_builder (builder, "std_agents");
                AgentPaneBinder.bind (window, bound_pane, agents_tab);
                AgentPaneBinder.install_actions (window, repo_actions, view_actions, agents_tab, bound_pane);

                var hist_list = builder.get_object ("standard_history_agents_list") as Gtk.ListBox;
                if (hist_list != null) {
                    var tab_ref = new WeakObjectRef (agents_tab);
                    var stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
                    var stack_ref = new WeakObjectRef (stack);
                    hist_list.bind_model (agents_tab.sessions, (item) => {
                        return AgentPaneBinder.create_session_row (item as AgentSessionViewModel);
                    });
                    hist_list.row_activated.connect ((row) => {
                        var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                        var st = stack_ref.get_obj () as Gtk.Stack;
                        int idx = row.get_index ();
                        if (t != null && idx >= 0 && (uint) idx < t.sessions.get_n_items ()) {
                            t.selected_session = t.sessions.get_item ((uint) idx) as AgentSessionViewModel;
                        }
                        if (st != null) {
                            st.set_visible_child_name ("page_agents");
                        }
                    });
                }
            }

            // Dock workspaces for all 3 StandardWindow modes
            var mode_workspaces = new Gee.HashMap<string, DockWorkspace> ();

            var hist_mounted = ViewHelpers.mount_dock_workspace (
                builder,
                "std_history_workspace_paned",
                {
                    new PanelMountEntry ("sidebar", "std_history_panel_sidebar"),
                    new PanelMountEntry ("graph", "std_history_panel_graph"),
                    new PanelMountEntry ("commit", "std_history_panel_commit"),
                    new PanelMountEntry ("files", "std_history_panel_files"),
                    new PanelMountEntry ("changes", "std_history_panel_changes")
                },
                Docking.STANDARD_HISTORY_PROFILE,
                window,
                null,
                false,
                false,
                hist_ctx
            );
            if (hist_mounted != null) {
                mode_workspaces.set ("page_history", hist_mounted.workspace);
                hist_mounted.panel_widgets.get ("sidebar").add_css_class ("sg-pane-recessed");
                hist_mounted.panel_widgets.get ("graph").add_css_class ("sg-pane");
                hist_mounted.panel_widgets.get ("files").add_css_class ("sg-pane");
                hist_mounted.panel_widgets.get ("changes").add_css_class ("sg-pane");
                ViewHelpers.convert_to_subtoolbar (builder, "std_history_graph_toolbar", "std_history_graph_title_label", null, true);
                ViewHelpers.convert_to_subtoolbar (builder, "std_history_files_toolbar", "std_history_files_title_label", null, true);
                ViewHelpers.convert_to_subtoolbar (
                    builder,
                    "std_history_changes_toolbar",
                    "std_history_changes_title_label",
                    null,   // bound to the changes view model
                    false
                );
            }

            var local_mounted = ViewHelpers.mount_dock_workspace (
                builder,
                "std_local_workspace_paned",
                {
                    new PanelMountEntry ("directories", "std_local_panel_directories"),
                    new PanelMountEntry ("files", "std_local_panel_files"),
                    new PanelMountEntry ("commit", "std_local_panel_commit"),
                    new PanelMountEntry ("recent_commits", "std_local_panel_recent_commits"),
                    new PanelMountEntry ("changes", "std_local_panel_changes")
                },
                Docking.STANDARD_LOCAL_FILES_PROFILE,
                window,
                null,
                false,
                false
            );
            if (local_mounted != null) {
                mode_workspaces.set ("page_local_files", local_mounted.workspace);
                ViewHelpers.strip_simple_header (local_mounted.panel_widgets.get ("directories"));
                local_mounted.panel_widgets.get ("directories").add_css_class ("sg-pane-recessed");
                ViewHelpers.strip_simple_header (local_mounted.panel_widgets.get ("recent_commits"));
                local_mounted.panel_widgets.get ("recent_commits").add_css_class ("sg-pane");
                local_mounted.panel_widgets.get ("files").add_css_class ("sg-pane");
                local_mounted.panel_widgets.get ("commit").add_css_class ("sg-pane");
                local_mounted.panel_widgets.get ("changes").add_css_class ("sg-pane");
                ViewHelpers.convert_to_subtoolbar (builder, "std_local_files_toolbar", "std_local_files_title_label", null, true);
                ViewHelpers.convert_to_subtoolbar (builder, "std_local_commit_toolbar", null, null, false);
                ViewHelpers.convert_to_subtoolbar (
                    builder,
                    "std_local_changes_toolbar",
                    "std_local_changes_title_label",
                    null,   // bound to the changes view model
                    false
                );
            }

            var agents_mounted = ViewHelpers.mount_dock_workspace (
                builder,
                "std_agents_workspace_paned",
                {
                    new PanelMountEntry ("sessions", "std_agents_panel_sessions"),
                    new PanelMountEntry ("conversation", "std_agents_panel_conversation"),
                    new PanelMountEntry ("composer", "std_agents_panel_composer")
                },
                Docking.STANDARD_AGENTS_PROFILE,
                window,
                null,
                false,
                false
            );
            if (agents_mounted != null) {
                mode_workspaces.set ("page_agents", agents_mounted.workspace);
                agents_mounted.panel_widgets.get ("sessions").add_css_class ("sg-pane-recessed");
                agents_mounted.panel_widgets.get ("composer").add_css_class ("sg-pane-recessed");
                agents_mounted.panel_widgets.get ("conversation").add_css_class ("sg-pane");
                ViewHelpers.convert_to_subtoolbar (builder, "std_agents_conversation_toolbar", null, null, false);
                var prompt_scroll = builder.get_object ("std_agents_prompt_scroll") as Gtk.Widget;
                if (prompt_scroll != null) {
                    prompt_scroll.set_vexpand (true);
                }
                var composer_sep = builder.get_object ("std_agents_composer_sep") as Gtk.Widget;
                if (composer_sep != null) {
                    Docking.detach_widget (composer_sep);
                }
            }

            var panels_menu_sec = builder.get_object ("standard_panels_menu_section") as GLib.Menu;
            View.set_mode_workspaces_for (window, mode_workspaces);

            var win_ref = new WeakWindowRef (window);
            ulong mode_flush_id = window.close_request.connect (() => {
                var w = win_ref.get_window ();
                var mw = (w != null) ? View.mode_workspaces_of (w) : null;
                if (mw != null) {
                    foreach (var ws in mw.values) {
                        if (ws.has_pending_save) {
                            ws.flush_save ();
                        }
                    }
                }
                return false;
            });
            WindowAttachments.of (window).track_handler (window, mode_flush_id);

            var stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            ModePageMeta[] pages = {
                new ModePageMeta (
                    "page_local_files",
                    "standard_mode_local_files_btn",
                    _("Local Files"),
                    /* TRANSLATORS: %s is the repository name. */
                    _("%s - NoGit (Local Files)").printf (repo_name)
                ),
                new ModePageMeta (
                    "page_history",
                    "standard_mode_history_btn",
                    _("History"),
                    /* TRANSLATORS: %s is the repository name. */
                    _("%s - NoGit (History)").printf (repo_name)
                ),
                new ModePageMeta (
                    "page_agents",
                    "standard_mode_agents_btn",
                    _("Agents"),
                    /* TRANSLATORS: %s is the repository name. */
                    _("%s - NoGit (Agents)").printf (repo_name)
                )
            };

            if (stack != null) {
                ModePageMeta? target_meta = null;
                string target_page = "page_history";
                foreach (var pm in pages) {
                    if (mode_page != null && mode_page == pm.page_name) {
                        target_page = pm.page_name;
                    }
                }

                var stack_ref = new WeakObjectRef (stack);
                var menu_ref = (panels_menu_sec != null) ? new WeakObjectRef (panels_menu_sec) : null;

                foreach (var pm in pages) {
                    if (pm.page_name == target_page) {
                        target_meta = pm;
                    }
                    var btn = builder.get_object (pm.button_id) as Gtk.ToggleButton;
                    if (btn != null) {
                        var btn_ref = new WeakObjectRef (btn);
                        btn.toggled.connect (() => {
                            var b = btn_ref.get_obj () as Gtk.ToggleButton;
                            if (b == null || !b.get_active ()) {
                                return;
                            }
                            var st = stack_ref.get_obj () as Gtk.Stack;
                            if (st != null) {
                                st.set_visible_child_name (pm.page_name);
                            }
                            var w = win_ref.get_window ();
                            if (w != null) {
                                w.set_title (pm.title);
                            }
                            if (w != null) {
                                var mw = View.mode_workspaces_of (w);
                                var menu = (menu_ref != null) ? (menu_ref.get_obj () as GLib.Menu) : null;
                                if (mw != null) {
                                    ViewHelpers.activate_mode_workspace (
                                        w,
                                        mw,
                                        menu,
                                        pm.page_name
                                    );
                                }
                            }
                        });
                    }
                }

                stack.set_visible_child_name (target_page);
                if (target_meta != null) {
                    window.set_title (target_meta.title);
                    var target_btn = builder.get_object (target_meta.button_id) as Gtk.ToggleButton;
                    if (target_btn != null) {
                        target_btn.set_active (true);
                    }
                }
                ViewHelpers.activate_mode_workspace (
                    window,
                    mode_workspaces,
                    panels_menu_sec,
                    target_page
                );
            }

            var stw_repo_actions = View.repo_actions_of (window);
            if (stw_repo_actions != null && stw_repo_actions.lookup_action ("add_branch") == null) {
                var act_add_branch = new GLib.SimpleAction ("add_branch", null);
                act_add_branch.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "add_branch_dialog", true);
                    }
                });
                stw_repo_actions.add_action (act_add_branch);
            }
            var add_branch_btn = builder.get_object ("std_btn_add_branch") as Gtk.Button;
            if (add_branch_btn != null) {
                add_branch_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        ((Gtk.Widget) w).activate_action ("repo.add_branch", null);
                    }
                });
            }
            return bound_pane;
        }

        /* The mode button of each mode page; choosing it switches the page and its menus. */
        private static string? mode_button_for (string page_name) {
            switch (page_name) {
                case "page_local_files": return "standard_mode_local_files_btn";
                case "page_history": return "standard_mode_history_btn";
                case "page_agents": return "standard_mode_agents_btn";
                default: return null;
            }
        }

        /* The amend message of the commit box is kept by a repository switch only after a confirmation. */
        public override bool has_unsaved_edits () {
            return commit_box_vm != null && commit_box_vm.amend_message_dirty;
        }

        public override string? carried_mode_page () {
            var stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            return stack != null ? stack.get_visible_child_name () : null;
        }

        public override void restore_mode_page (string page_name) {
            string? btn_id = mode_button_for (page_name);
            var btn = (btn_id != null) ? builder.get_object (btn_id) as Gtk.ToggleButton : null;
            if (btn != null) {
                btn.set_active (true);
            }
        }
    }
}
