using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Standard window: History, Local Files and Agents modes, each with its own dock workspace.
     * Stage 4.7: History and Local Files are bound to view models over the window's repository
     * session (read-only); Agents still shows sample sessions (agent integration is later work).
     */
    public class StandardWindowView : View {
        protected override bool owns_title { get { return true; } }

        private MainWindowModels? models = null;

        public StandardWindowViewModel? window_vm { get { return models != null ? models.window_vm : null; } }
        public BranchesPanelViewModel? branches_vm { get { return models != null ? models.branches_vm : null; } }
        public ReflogListViewModel? reflog_vm { get { return models != null ? models.reflog_vm : null; } }
        public GraphPanelViewModel? graph_vm { get { return models != null ? models.graph_vm : null; } }
        public CommitDetailsViewModel? details_vm { get { return models != null ? models.details_vm : null; } }
        public FilesPanelViewModel? files_vm { get { return models != null ? models.files_vm : null; } }
        public ChangesPanelViewModel? history_changes_vm { get { return models != null ? models.history_changes_vm : null; } }
        public WorkingTreeViewModel? working_tree_vm { get { return models != null ? models.working_tree_vm : null; } }
        public ChangesPanelViewModel? local_changes_vm { get { return models != null ? models.local_changes_vm : null; } }
        public JournalPanelViewModel? journal_vm { get { return models != null ? models.journal_vm : null; } }
        public CommitBoxViewModel? commit_box_vm { get { return models != null ? models.commit_box_vm : null; } }
        public OperationBannerViewModel? banner_vm { get { return models != null ? models.banner_vm : null; } }
        public SubmoduleSyncBannerViewModel? sync_banner_vm { get { return models != null ? models.sync_banner_vm : null; } }
        public AgentRepoTabViewModel? agents_tab_vm { get { return models != null ? models.agents_tab_vm : null; } }
        public RepositorySwitcherViewModel? repo_switcher_vm { get { return models != null ? models.repo_switcher_vm : null; } }

        protected override void configure () {
            var session = context.session;
            var settings = context.services.settings;
            models = new MainWindowModels (context);
            RepoSwitcher.attach (builder, window, repo_switcher_vm);
            var _init_win = window_vm; // ensure status_vm returns window_vm
            if (_init_win == null) {
                return;
            }

            bind_header (builder, window_vm, working_tree_vm);
            models.link_commit_selection ();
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
            models.populate_panel_context (hist_ctx, Docking.STANDARD_HISTORY_PROFILE);

            var local_ctx = new PanelContext (
                builder,
                window,
                Docking.STANDARD_LOCAL_FILES_PROFILE.id_prefix,
                screen_id,
                context,
                repo_actions,
                view_actions
            );
            models.populate_panel_context (local_ctx, Docking.STANDARD_LOCAL_FILES_PROFILE);

            var agents_ctx = new PanelContext (
                builder,
                window,
                Docking.STANDARD_AGENTS_PROFILE.id_prefix,
                screen_id,
                context,
                repo_actions,
                view_actions
            );
            models.populate_panel_context (agents_ctx, Docking.STANDARD_AGENTS_PROFILE);

            var dir = session.info.work_tree ?? session.info.git_dir;
            configure_standard_window (
                builder, window, repo_actions, view_actions, agents_tab_vm, spec.mode_page, dir.get_basename () ?? "",
                hist_ctx, local_ctx, agents_ctx
            );
            MainMenus.install (builder, "standard_menubar", "standard");
        }

        protected override void cleanup () {
            if (models != null) {
                models.dispose_all ();
                models = null;
            }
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

        internal static void configure_standard_window (
            Gtk.Builder builder,
            Gtk.Window window,
            GLib.SimpleActionGroup repo_actions,
            GLib.SimpleActionGroup view_actions,
            AgentRepoTabViewModel? agents_tab,
            string? mode_page,
            string repo_name,
            PanelContext? hist_ctx = null,
            PanelContext? local_ctx = null,
            PanelContext? agents_ctx = null
        ) {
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
                false,
                local_ctx
            );
            if (local_mounted != null) {
                mode_workspaces.set ("page_local_files", local_mounted.workspace);
                ViewHelpers.strip_simple_header (local_mounted.panel_widgets.get ("directories"));
                local_mounted.panel_widgets.get ("directories").add_css_class ("sg-pane-recessed");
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
                false,
                agents_ctx
            );
            if (agents_mounted != null) {
                mode_workspaces.set ("page_agents", agents_mounted.workspace);
            }

            MainMenus.ensure_loaded (builder);
            var panels_menu_sec = builder.get_object ("panels_menu_section") as GLib.Menu;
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
                        var action_map = window as GLib.ActionMap;
                        if (action_map != null) {
                            string act_name = pm.page_name.replace ("page_", "mode_");
                            if (action_map.lookup_action (act_name) == null) {
                                var mode_act = new GLib.SimpleAction (act_name, null);
                                mode_act.activate.connect (() => {
                                    var b = btn_ref.get_obj () as Gtk.ToggleButton;
                                    if (b != null) {
                                        b.set_active (true);
                                    }
                                });
                                action_map.add_action (mode_act);
                            }
                        }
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
