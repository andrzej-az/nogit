using NoGit.Core;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Unified main application window controller hosting both Classic (`main_chrome_classic.ui`:
     * Log & Working Tree) and Standard (`main_chrome_standard.ui`: History / Local Files / Agents)
     * chrome layouts and mounting dockable panels from PanelCatalog.
     */
    public class MainWindowView : View {
        protected override bool owns_title { get { return true; } }

        private MainWindowModels? models = null;
        public MainLayout? layout { get; private set; }

        public StandardWindowViewModel? window_vm { get { return models != null ? models.window_vm : null; } }
        public RepositoriesPanelViewModel? repositories_vm { get { return models != null ? models.repositories_vm : null; } }
        public BranchesPanelViewModel? branches_vm { get { return models != null ? models.branches_vm : null; } }
        public ReflogListViewModel? reflog_vm { get { return models != null ? models.reflog_vm : null; } }
        public GraphPanelViewModel? graph_vm { get { return models != null ? models.graph_vm : null; } }
        public CommitDetailsViewModel? details_vm { get { return models != null ? models.details_vm : null; } }
        public FilesPanelViewModel? files_vm { get { return models != null ? models.files_vm : null; } }
        public ChangesPanelViewModel? history_changes_vm { get { return models != null ? models.history_changes_vm : null; } }
        public WorkingTreeViewModel? working_tree_vm { get { return models != null ? models.working_tree_vm : null; } }
        public ChangesPanelViewModel? local_changes_vm { get { return models != null ? models.local_changes_vm : null; } }
        public ChangesPanelViewModel? changes_vm {
            get {
                if (models == null) {
                    return null;
                }
                return (layout != null && layout.window_kind == "wt")
                    ? models.local_changes_vm
                    : models.history_changes_vm;
            }
        }
        public JournalPanelViewModel? journal_vm { get { return models != null ? models.journal_vm : null; } }
        public CommitBoxViewModel? commit_box_vm { get { return models != null ? models.commit_box_vm : null; } }
        public RepositoryStatusViewModel? status_vm { get { return models != null ? models.status_vm : null; } }
        public OperationBannerViewModel? banner_vm { get { return models != null ? models.banner_vm : null; } }
        public SubmoduleSyncBannerViewModel? sync_banner_vm { get { return models != null ? models.sync_banner_vm : null; } }
        public AgentRepoTabViewModel? agents_tab_vm { get { return models != null ? models.agents_tab_vm : null; } }
        public RepositorySwitcherViewModel? repo_switcher_vm { get { return models != null ? models.repo_switcher_vm : null; } }

        private const string NO_REPO_EMPTY_MESSAGE =
            N_ ("No repository open. Use Repository → Open, Clone or Initialize.");

        protected override void configure () {
            layout = MainLayout.for_screen (screen_id);
            if (context == null || context.session == null) {
                configure_empty ();
                return;
            }
            models = new MainWindowModels (context);
            if (layout.chrome == MainChromeKind.CLASSIC) {
                if (layout.window_kind == "log") {
                    configure_log ();
                } else {
                    configure_working_tree ();
                }
            } else {
                configure_standard ();
            }
        }

        // ---- Empty Main Window (no open repository) ----------------------------------------------

        private void configure_empty () {
            window.set_title (_("NoGit"));
            string empty_msg = _ (NO_REPO_EMPTY_MESSAGE);
            if (layout.chrome == MainChromeKind.CLASSIC) {
                configure_classic_empty (empty_msg);
            } else {
                configure_standard_empty (empty_msg);
            }
        }

        private void configure_classic_empty (string empty_msg) {
            DockProfile profile = (layout.window_kind == "log")
                ? Docking.LOG_PROFILE
                : Docking.WORKING_TREE_PROFILE;
            ViewHelpers.mount_empty_workspace (
                builder, "chrome_workspace_paned", profile, window, empty_msg
            );
            foreach (unowned string id in new string[] {
                "chrome_pull_btn", "chrome_sync_btn", "chrome_push_btn",
                "chrome_stash_btn", "chrome_apply_btn", "chrome_log_btn", "chrome_gitflow_btn"
            }) {
                var w = builder.get_object (id) as Gtk.Widget;
                if (w != null) {
                    w.set_sensitive (false);
                }
            }
            set_label_text (builder, "chrome_status_activity_label", _("No repository open"));
            set_label_text (builder, "chrome_status_counts_label", "");
            set_label_text (builder, "chrome_status_right_label", "");
            MainMenus.install (builder, "chrome_menubar", layout.window_kind);
        }

        private void configure_standard_empty (string empty_msg) {
            RepoSwitcher.attach_empty (builder, window, context != null ? context.services : null);
            foreach (unowned string id in new string[] {
                "standard_head_pill", "standard_head_ahead_behind",
                "standard_mode_local_files_badge", "standard_mode_agents_badge",
                "std_history_push_badge", "std_local_push_badge"
            }) {
                var w = builder.get_object (id) as Gtk.Widget;
                if (w != null) {
                    w.set_visible (false);
                }
            }
            foreach (unowned string id in new string[] {
                "std_history_pull_btn", "std_local_pull_btn", "std_btn_add_branch"
            }) {
                var w = builder.get_object (id) as Gtk.Widget;
                if (w != null) {
                    w.set_sensitive (false);
                }
            }
            set_label_text (builder, "standard_status_label", _("No repository open"));
            set_label_text (builder, "standard_status_right_label", "");

            var mode_workspaces = new Gee.HashMap<string, DockWorkspace> ();
            var hist_ws = ViewHelpers.mount_empty_workspace (
                builder, "std_history_workspace_paned", Docking.STANDARD_HISTORY_PROFILE, window, empty_msg, false
            );
            if (hist_ws != null) {
                mode_workspaces.set ("page_history", hist_ws);
            }
            var local_ws = ViewHelpers.mount_empty_workspace (
                builder, "std_local_workspace_paned", Docking.STANDARD_LOCAL_FILES_PROFILE, window, empty_msg, false
            );
            if (local_ws != null) {
                mode_workspaces.set ("page_local_files", local_ws);
            }
            var agents_ws = ViewHelpers.mount_empty_workspace (
                builder, "std_agents_workspace_paned", Docking.STANDARD_AGENTS_PROFILE, window, empty_msg, false
            );
            if (agents_ws != null) {
                mode_workspaces.set ("page_agents", agents_ws);
            }

            wire_standard_mode_switcher (
                builder, window, mode_workspaces, null,
                (spec != null) ? spec.mode_page : null, null
            );
            MainMenus.install (builder, "standard_menubar", "standard");
        }

        private static void set_label_text (Gtk.Builder builder, string id, string text) {
            var lbl = builder.get_object (id) as Gtk.Label;
            if (lbl != null) {
                lbl.set_text (text);
            }
        }

        protected override void cleanup () {
            if (models != null) {
                models.dispose_all ();
                models = null;
            }
            layout = null;
        }

        // ---- Classic: Log ------------------------------------------------------------------------

        private void configure_log () {
            var session = context.session;
            var settings = context.services.settings;
            models.link_branch_visibility ();
            models.link_commit_selection (context.inspect_commit);
            install_log_tools (window, repo_actions, files_vm);
            foreach (unowned string name in new string[] { "stage", "unstage", "discard" }) {
                var act = new GLib.SimpleAction (name, null);
                act.set_enabled (false);
                repo_actions.add_action (act);
            }
            BranchActions.install (window, repo_actions, session, branches_vm, graph_vm);
            TagAndStashActions.install (window, repo_actions, session, branches_vm, graph_vm);
            HistoryActions.install (
                window, repo_actions, view_actions, session, settings, status_vm, graph_vm
            );
            RemoteActions.install (window, repo_actions, session, settings);
            SubmoduleActions.install (window, repo_actions, context.services, session);

            var workspace_widget = builder.get_object ("chrome_workspace_paned") as Gtk.Widget;
            OperationBanner.attach_before (
                workspace_widget,
                window,
                banner_vm,
                builder.get_object ("chrome_abort_btn") as Gtk.Button
            );
            SubmoduleSyncBanner.attach_before (
                workspace_widget,
                window,
                sync_banner_vm,
                context.services
            );
            CommitGraphOfferBanner.attach_before (
                workspace_widget,
                window,
                session,
                graph_vm
            );
            NetworkStatusBar.attach_after (builder.get_object ("chrome_status_activity_label") as Gtk.Widget, status_vm);
            if (session.operations != null) {
                OperationFeedback.attach (window, session.operations);
            }
            bind_log_status_bar (builder, window, status_vm, graph_vm, files_vm);

            var log_btn = builder.get_object ("chrome_log_btn") as Gtk.Widget;
            if (log_btn != null) {
                log_btn.set_visible (false);
            }

            var panel_ctx = new PanelContext (
                builder,
                window,
                Docking.LOG_PROFILE.id_prefix,
                screen_id,
                context,
                repo_actions,
                view_actions
            );
            models.populate_panel_context (panel_ctx, Docking.LOG_PROFILE);
            ViewHelpers.mount_dock_workspace (
                builder,
                "chrome_workspace_paned",
                new PanelMountEntry[0],
                Docking.LOG_PROFILE,
                window,
                null,
                true,
                true,
                panel_ctx
            );

            MainMenus.install (builder, "chrome_menubar", "log");
            if (session.info.is_bare || session.info.work_tree == null) {
                configure_bare_mode (builder, window, repo_actions);
            }
        }

        private static void install_log_tools (Gtk.Window window, GLib.SimpleActionGroup group, FilesPanelViewModel files) {
            var f_ref = new WeakObjectRef (files);
            ToolActions.install (window, group, () => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                if (f == null || f.selected == null) {
                    return null;
                }
                if (f.selected.working_row != null) {
                    return new FileTarget.from_working_row (f.selected.working_row);
                }
                return f.commit_oid != null ? new FileTarget.from_file_row (f.commit_oid, f.selected) : null;
            });
        }

        private static void bind_log_status_bar (
            Gtk.Builder builder,
            Gtk.Window window,
            RepositoryStatusViewModel status,
            GraphPanelViewModel graph,
            FilesPanelViewModel files
        ) {
            window.set_title (status.title_for (_("Log")));
            var activity = builder.get_object ("chrome_status_activity_label") as Gtk.Label;
            if (activity != null) {
                status.bind_property ("activity-text", activity, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var count = builder.get_object ("chrome_status_counts_label") as Gtk.Label;
            if (count != null) {
                files.bind_property ("total-count", count, "label", GLib.BindingFlags.SYNC_CREATE, files_text);
            }
            var right = builder.get_object ("chrome_status_right_label") as Gtk.Label;
            if (right != null) {
                var right_ref = new WeakObjectRef (right);
                var g_ref = new WeakObjectRef (graph);
                var s_ref = new WeakObjectRef (status);
                string repo = status.repo_name;
                graph.rows_changed.connect (() => {
                    update_commit_count (
                        right_ref.get_obj () as Gtk.Label,
                        g_ref.get_obj () as GraphPanelViewModel,
                        s_ref.get_obj () as RepositoryStatusViewModel,
                        repo
                    );
                });
                status.notify["is-sparse-checkout"].connect (() => {
                    update_commit_count (
                        right_ref.get_obj () as Gtk.Label,
                        g_ref.get_obj () as GraphPanelViewModel,
                        s_ref.get_obj () as RepositoryStatusViewModel,
                        repo
                    );
                });
                update_commit_count (right, graph, status, repo);
            }
        }

        private static void update_commit_count (
            Gtk.Label? label,
            GraphPanelViewModel? graph,
            RepositoryStatusViewModel? status,
            string repo
        ) {
            if (label == null || graph == null) {
                return;
            }
            int shown_commits = int.max (0, graph.row_count - (graph.has_working_tree_row ? 1 : 0));
            string shown;
            if (graph.filter_active) {
                if (graph.stream_paused && !graph.stream_completed) {
                    /* TRANSLATORS: First %d is filtered match count, second %d is loaded commit count before pause. */
                    shown = ngettext ("%d match in the first %d commits", "%d matches in the first %d commits", (ulong) shown_commits).printf (shown_commits, graph.commit_count);
                } else {
                    /* TRANSLATORS: First %d is filtered visible commit count, second %d is total loaded commit count. */
                    shown = ngettext ("%d of %d commit shown", "%d of %d commits shown", (ulong) graph.commit_count).printf (shown_commits, graph.commit_count);
                }
            } else if (graph.stream_paused) {
                /* TRANSLATORS: Status bar count when paged log loading paused. */
                shown = ngettext ("Loaded %d commit · scroll for more", "Loaded %d commits · scroll for more", (ulong) graph.commit_count).printf (graph.commit_count);
            } else if (graph.had_backpressure && graph.stream_completed) {
                shown = ngettext ("All %d commit", "All %d commits", (ulong) graph.commit_count).printf (graph.commit_count);
            } else {
                shown = ngettext ("%d commit shown", "%d commits shown", (ulong) graph.commit_count).printf (graph.commit_count);
            }
            string sparse_suffix = (status != null && status.is_sparse_checkout) ? _(" · Sparse checkout") : "";
            string net_suffix = (status != null && status.is_network_polling) ? _(" · Polling (network folder)") : "";
            string bare_suffix = (status != null && status.session.info.is_bare) ? _(" · Bare") : "";
            label.set_label ("%s · %s%s%s%s".printf (repo, shown, bare_suffix, sparse_suffix, net_suffix));
        }

        private static bool files_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            uint n = src.get_uint ();
            dst.set_string (ngettext ("%u file", "%u files", n).printf (n));
            return true;
        }

        private static void configure_bare_mode (
            Gtk.Builder builder,
            Gtk.Window window,
            GLib.SimpleActionGroup repo_actions
        ) {
            foreach (unowned string name in new string[] {
                "stage", "unstage", "discard", "index_editor", "conflict_solver",
                "save_stash", "pull", "pull_dialog", "sync", "merge", "rebase",
                "interactive_rebase", "git_flow", "switch", "checkout_commit",
                "cherry_pick", "revert", "abort_operation"
            }) {
                var act = repo_actions.lookup_action (name) as GLib.SimpleAction;
                if (act != null) {
                    act.set_enabled (false);
                }
            }
            foreach (unowned string bare_only in new string[] { "bare_open_standard", "bare_open_wt" }) {
                var disabled = new GLib.SimpleAction (bare_only, null);
                disabled.set_enabled (false);
                repo_actions.add_action (disabled);
            }
            var menubar = builder.get_object ("chrome_menubar") as Gtk.PopoverMenuBar;
            if (menubar != null) {
                var root_menu = builder.get_object ("main_menu_model") as GLib.Menu;
                if (root_menu != null) {
                    string tip = "Not available for bare repositories (requires a working tree)";
                    var win_sub = new GLib.Menu ();
                    var std_item = new GLib.MenuItem ("Standard Window", "repo.bare_open_standard");
                    std_item.set_attribute_value ("tooltip", new GLib.Variant.string (tip));
                    win_sub.append_item (std_item);
                    var wt_item = new GLib.MenuItem (_("Working Tree Window"), "repo.bare_open_wt");
                    wt_item.set_attribute_value ("tooltip", new GLib.Variant.string (tip));
                    win_sub.append_item (wt_item);
                    for (int i = 0; i < root_menu.get_n_items (); i++) {
                        string? lbl = null;
                        root_menu.get_item_attribute (i, GLib.Menu.ATTRIBUTE_LABEL, "s", out lbl);
                        if (lbl == "Window") {
                            root_menu.remove (i);
                            root_menu.insert_submenu (i, "Window", win_sub);
                            break;
                        }
                    }
                    menubar.set_tooltip_text (_("Bare repository mode: working-tree actions and Working Tree / Standard windows are disabled"));
                }
            }
            var app = window.get_application ();
            if (app != null) {
                foreach (unowned string app_act in new string[] { "open_standard", "open_wt" }) {
                    var a = app.lookup_action (app_act) as GLib.SimpleAction;
                    if (a != null) {
                        a.set_enabled (false);
                    }
                }
            }
        }

        // ---- Classic: Working Tree ---------------------------------------------------------------

        private void configure_working_tree () {
            var session = context.session;
            var settings = context.services.settings;
            bind_wt_status_bar (builder, working_tree_vm, status_vm, session);
            install_wt_tools (window, repo_actions, working_tree_vm);
            WorkingTreeActions.install (window, repo_actions, working_tree_vm, session.operations);
            BranchActions.install (window, repo_actions, session, branches_vm);
            TagAndStashActions.install (window, repo_actions, session, branches_vm);
            HistoryActions.install (window, repo_actions, view_actions, session, settings, status_vm, null, null, commit_box_vm);
            RemoteActions.install (window, repo_actions, session, settings);
            SubmoduleActions.install (window, repo_actions, context.services, session);

            var workspace_widget = builder.get_object ("chrome_workspace_paned") as Gtk.Widget;
            OperationBanner.attach_before (
                workspace_widget,
                window,
                banner_vm,
                builder.get_object ("chrome_abort_btn") as Gtk.Button
            );
            SubmoduleSyncBanner.attach_before (
                workspace_widget,
                window,
                sync_banner_vm,
                context.services
            );
            NetworkStatusBar.attach_after (builder.get_object ("chrome_status_activity_label") as Gtk.Widget, status_vm);
            if (session.operations != null) {
                OperationFeedback.attach (window, session.operations);
            }
            window.set_title (status_vm.title_for (_("Working Tree")));
            var activity = builder.get_object ("chrome_status_activity_label") as Gtk.Label;
            if (activity != null) {
                status_vm.bind_property ("activity-text", activity, "label", GLib.BindingFlags.SYNC_CREATE);
            }

            var log_btn = builder.get_object ("chrome_log_btn") as Gtk.Widget;
            if (log_btn != null) {
                log_btn.set_visible (true);
            }

            var panel_ctx = new PanelContext (
                builder,
                window,
                Docking.WORKING_TREE_PROFILE.id_prefix,
                screen_id,
                context,
                repo_actions,
                view_actions
            );
            models.populate_panel_context (panel_ctx, Docking.WORKING_TREE_PROFILE);
            ViewHelpers.mount_dock_workspace (
                builder,
                "chrome_workspace_paned",
                new PanelMountEntry[0],
                Docking.WORKING_TREE_PROFILE,
                window,
                null,
                true,
                true,
                panel_ctx
            );

            MainMenus.install (builder, "chrome_menubar", "wt");
        }

        private static void install_wt_tools (Gtk.Window window, GLib.SimpleActionGroup group, WorkingTreeViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            ToolActions.install (window, group, () => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                return (v != null && v.selected != null) ? new FileTarget.from_working_row (v.selected) : null;
            });
        }

        private static void bind_wt_status_bar (
            Gtk.Builder builder,
            WorkingTreeViewModel vm,
            RepositoryStatusViewModel status_vm,
            NoGit.Services.RepositorySession session
        ) {
            var counts = builder.get_object ("chrome_status_counts_label") as Gtk.Label;
            if (counts != null) {
                vm.bind_property ("summary-text", counts, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var right = builder.get_object ("chrome_status_right_label") as Gtk.Label;
            if (right != null) {
                var dir = session.info.work_tree ?? session.info.git_dir;
                string base_name = dir.get_basename () ?? "";
                var r_ref = new WeakObjectRef (right);
                var s_ref = new WeakObjectRef (status_vm);
                status_vm.notify["is-sparse-checkout"].connect (() => {
                    var l = r_ref.get_obj () as Gtk.Label;
                    var sv = s_ref.get_obj () as RepositoryStatusViewModel;
                    if (l != null && sv != null) {
                        l.set_label (format_wt_right_status (base_name, sv));
                    }
                });
                status_vm.notify["is-network-polling"].connect (() => {
                    var l = r_ref.get_obj () as Gtk.Label;
                    var sv = s_ref.get_obj () as RepositoryStatusViewModel;
                    if (l != null && sv != null) {
                        l.set_label (format_wt_right_status (base_name, sv));
                    }
                });
                right.set_label (format_wt_right_status (base_name, status_vm));
            }
        }

        private static string format_wt_right_status (string base_name, RepositoryStatusViewModel status_vm) {
            string suffix = "";
            if (status_vm.is_sparse_checkout) {
                suffix += _(" · Sparse checkout");
            }
            if (status_vm.is_network_polling) {
                suffix += _(" · Polling (network folder)");
            }
            /* TRANSLATORS: First %s is repo directory name, second is optional status suffix. */
            return _("%s · Index vs. Working Tree%s").printf (base_name, suffix);
        }

        // ---- Standard ----------------------------------------------------------------------------

        private void configure_standard () {
            var session = context.session;
            var settings = context.services.settings;
            RepoSwitcher.attach (builder, window, repo_switcher_vm);
            var init_win = window_vm; // ensure status_vm returns window_vm
            if (init_win == null) {
                return;
            }

            bind_standard_header (builder, window_vm, working_tree_vm);
            models.link_commit_selection ();
            var mode_stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            install_standard_tools (window, repo_actions, mode_stack, files_vm, working_tree_vm);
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
                builder, window, Docking.STANDARD_HISTORY_PROFILE.id_prefix,
                screen_id, context, repo_actions, view_actions
            );
            models.populate_panel_context (hist_ctx, Docking.STANDARD_HISTORY_PROFILE);

            var local_ctx = new PanelContext (
                builder, window, Docking.STANDARD_LOCAL_FILES_PROFILE.id_prefix,
                screen_id, context, repo_actions, view_actions
            );
            models.populate_panel_context (local_ctx, Docking.STANDARD_LOCAL_FILES_PROFILE);

            var agents_ctx = new PanelContext (
                builder, window, Docking.STANDARD_AGENTS_PROFILE.id_prefix,
                screen_id, context, repo_actions, view_actions
            );
            models.populate_panel_context (agents_ctx, Docking.STANDARD_AGENTS_PROFILE);

            var dir = session.info.work_tree ?? session.info.git_dir;
            configure_standard_chrome (
                builder, window, spec.mode_page, dir.get_basename () ?? "",
                hist_ctx, local_ctx, agents_ctx
            );
            MainMenus.install (builder, "standard_menubar", "standard");
        }

        private static void install_standard_tools (
            Gtk.Window window,
            GLib.SimpleActionGroup group,
            Gtk.Stack? stack,
            FilesPanelViewModel files,
            WorkingTreeViewModel wt
        ) {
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

        private static void bind_standard_header (Gtk.Builder builder, StandardWindowViewModel vm, WorkingTreeViewModel wt) {
            bind_label (builder, "standard_head_pill", vm, "head-pill-text", false);
            bind_label (builder, "standard_head_ahead_behind", vm, "ahead-behind", true);
            bind_label (builder, "std_history_push_badge", vm, "push-count-text", true);
            bind_label (builder, "std_local_push_badge", vm, "push-count-text", true);
            bind_label (builder, "standard_status_right_label", vm, "status-text", false);
            var status = builder.get_object ("standard_status_label") as Gtk.Label;
            var stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            if (status != null && stack != null) {
                var status_ref = new WeakObjectRef (status);
                var stack_ref = new WeakObjectRef (stack);
                var vm_ref = new WeakObjectRef (vm);
                vm.notify["activity-text"].connect (() => {
                    update_standard_status_label (status_ref, stack_ref, vm_ref);
                });
                stack.notify["visible-child-name"].connect (() => {
                    update_standard_status_label (status_ref, stack_ref, vm_ref);
                });
                update_standard_status_label (status_ref, stack_ref, vm_ref);
            }
            var badge = builder.get_object ("standard_mode_local_files_badge") as Gtk.Label;
            if (badge != null) {
                wt.bind_property ("changed-count", badge, "label", GLib.BindingFlags.SYNC_CREATE, uint_to_text);
                wt.bind_property ("changed-count", badge, "visible", GLib.BindingFlags.SYNC_CREATE, uint_to_visible);
            }
        }

        private static void update_standard_status_label (WeakObjectRef status_ref, WeakObjectRef stack_ref, WeakObjectRef vm_ref) {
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

        private static void configure_standard_chrome (
            Gtk.Builder builder,
            Gtk.Window window,
            string? mode_page,
            string repo_name,
            PanelContext hist_ctx,
            PanelContext local_ctx,
            PanelContext agents_ctx
        ) {
            var mode_workspaces = new Gee.HashMap<string, DockWorkspace> ();

            var hist_mounted = ViewHelpers.mount_dock_workspace (
                builder,
                "std_history_workspace_paned",
                new PanelMountEntry[0],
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
                new PanelMountEntry[0],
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
                new PanelMountEntry[0],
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
            wire_standard_mode_switcher (builder, window, mode_workspaces, panels_menu_sec, mode_page, repo_name);

            var win_ref = new WeakWindowRef (window);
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

        private static void wire_standard_mode_switcher (
            Gtk.Builder builder,
            Gtk.Window window,
            Gee.HashMap<string, DockWorkspace> mode_workspaces,
            GLib.Menu? panels_menu_sec,
            string? mode_page,
            string? repo_name
        ) {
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
            if (stack == null) {
                return;
            }
            bool empty = (repo_name == null);
            ModePageMeta[] pages = {
                new ModePageMeta (
                    "page_local_files",
                    "standard_mode_local_files_btn",
                    _("Local Files"),
                    /* TRANSLATORS: %s is the repository name. */
                    empty ? _("NoGit") : _("%s - NoGit (Local Files)").printf (repo_name)
                ),
                new ModePageMeta (
                    "page_history",
                    "standard_mode_history_btn",
                    _("History"),
                    /* TRANSLATORS: %s is the repository name. */
                    empty ? _("NoGit") : _("%s - NoGit (History)").printf (repo_name)
                ),
                new ModePageMeta (
                    "page_agents",
                    "standard_mode_agents_btn",
                    _("Agents"),
                    /* TRANSLATORS: %s is the repository name. */
                    empty ? _("NoGit") : _("%s - NoGit (Agents)").printf (repo_name)
                )
            };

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
                            var mw = View.mode_workspaces_of (w);
                            var menu = (menu_ref != null) ? (menu_ref.get_obj () as GLib.Menu) : null;
                            if (mw != null) {
                                ViewHelpers.activate_mode_workspace (w, mw, menu, pm.page_name);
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
                var btn = builder.get_object (target_meta.button_id) as Gtk.ToggleButton;
                if (btn != null) {
                    btn.set_active (true);
                }
            }
            ViewHelpers.activate_mode_workspace (window, mode_workspaces, panels_menu_sec, target_page);
        }

        // ---- Shared helpers & carried navigation state -------------------------------------------

        /** Branches unchecked in the branches panel are filtered out of the graph. */
        internal static void link_branch_visibility (BranchesPanelViewModel branches, GraphPanelViewModel graph) {
            var b_ref = new WeakObjectRef (branches);
            var g_ref = new WeakObjectRef (graph);
            branches.graph_visibility_changed.connect (() => {
                var b = b_ref.get_obj () as BranchesPanelViewModel;
                var g = g_ref.get_obj () as GraphPanelViewModel;
                if (b != null && g != null) {
                    g.set_hidden_branches (b.hidden_branches ());
                }
            });
        }

        public override bool has_unsaved_edits () {
            return models != null && models.commit_box_vm != null && models.commit_box_vm.amend_message_dirty;
        }

        public override string? carried_mode_page () {
            if (layout == null || layout.chrome != MainChromeKind.STANDARD) {
                return null;
            }
            var stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            return stack != null ? stack.get_visible_child_name () : null;
        }

        public override void restore_mode_page (string page_name) {
            if (layout == null || layout.chrome != MainChromeKind.STANDARD) {
                return;
            }
            string? btn_id = null;
            switch (page_name) {
                case "page_local_files": btn_id = "standard_mode_local_files_btn"; break;
                case "page_history": btn_id = "standard_mode_history_btn"; break;
                case "page_agents": btn_id = "standard_mode_agents_btn"; break;
                default: break;
            }
            var btn = (btn_id != null) ? builder.get_object (btn_id) as Gtk.ToggleButton : null;
            if (btn != null) {
                btn.set_active (true);
            }
        }

        public override string? carried_repos_filter () {
            if (layout == null || layout.chrome != MainChromeKind.CLASSIC) {
                return null;
            }
            var e = builder.get_object ("%s_repos_filter".printf (layout.window_kind)) as Gtk.SearchEntry;
            return e != null ? e.get_text () : null;
        }

        public override void restore_repos_filter (string text) {
            if (layout == null || layout.chrome != MainChromeKind.CLASSIC) {
                return;
            }
            var e = builder.get_object ("%s_repos_filter".printf (layout.window_kind)) as Gtk.SearchEntry;
            if (e != null) {
                e.set_text (text);
            }
        }
    }
}
