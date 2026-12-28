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
        private Gee.ArrayList<ToolbarBuilder> toolbar_builders = new Gee.ArrayList<ToolbarBuilder> ();
        private WeakObjectRef? toolbar_settings_ref = null;
        private ulong toolbar_settings_handler_id = 0;

        public StandardWindowViewModel? window_vm { get { return models != null ? models.window_vm : null; } }
        public RepositoriesPanelViewModel? repositories_vm { get { return models != null ? models.repositories_vm : null; } }
        public BranchesPanelViewModel? branches_vm { get { return models != null ? models.branches_vm : null; } }
        public WorktreesPanelViewModel? worktrees_vm { get { return models != null ? models.worktrees_vm : null; } }
        public WorktreeSwitcherViewModel? worktree_switcher_vm { get { return models != null ? models.worktree_switcher_vm : null; } }
        public ReflogListViewModel? reflog_vm { get { return models != null ? models.reflog_vm : null; } }
        public GraphPanelViewModel? graph_vm { get { return models != null ? models.graph_vm : null; } }
        public CommitDetailsViewModel? details_vm { get { return models != null ? models.details_vm : null; } }
        public FilesPanelViewModel? files_vm { get { return models != null ? models.files_vm : null; } }
        public ChangesPanelViewModel? history_changes_vm { get { return models != null ? models.history_changes_vm : null; } }
        public WorkingTreeViewModel? working_tree_vm { get { return models != null ? models.working_tree_vm : null; } }
        public ChangesPanelViewModel? local_changes_vm { get { return models != null ? models.local_changes_vm : null; } }
        public WorktreeEditViewModel? local_edit_vm { get { return models != null ? models.local_edit_vm : null; } }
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
            try {
                layout = MainLayout.for_screen (screen_id);
                if (context == null || context.session == null) {
                    configure_empty ();
                    return;
                }
                models = new MainWindowModels (context, layout.chrome);
                if (layout.chrome == MainChromeKind.CLASSIC) {
                    if (layout.window_kind == "log") {
                        configure_log ();
                    } else {
                        configure_working_tree ();
                    }
                } else {
                    configure_standard ();
                }
                install_window_services ();
                MainMenus.install (builder, layout.menubar_id, layout.window_kind);
                configure_toolbars (context.services.settings);
                if (layout.chrome == MainChromeKind.CLASSIC) {
                    var profile = (layout.window_kind == "log")
                        ? Docking.LOG_PROFILE
                        : Docking.WORKING_TREE_PROFILE;
                    MainMenus.populate_panels_menu (
                        builder.get_object ("panels_menu_section") as GLib.Menu,
                        profile
                    );
                }
                if (layout.window_kind == "log"
                    && (context.session.info.is_bare || context.session.info.work_tree == null)) {
                    configure_bare_mode (builder, window, repo_actions);
                }
            } catch (GLib.Error e) {
                // View.load / load_into rethrow it, so the caller sees the failure and the
                // navigator rolls back to the previous screen instead of leaving a half-built window.
                configure_error = e.copy ();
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
            if (toolbar_settings_handler_id != 0 && toolbar_settings_ref != null) {
                var s = toolbar_settings_ref.get_obj () as NoGit.Services.SettingsService;
                if (s != null) {
                    s.disconnect (toolbar_settings_handler_id);
                }
                toolbar_settings_handler_id = 0;
                toolbar_settings_ref = null;
            }
            toolbar_builders.clear ();
            if (models != null) {
                models.dispose_all ();
                models = null;
            }
            layout = null;
        }

        private void configure_toolbars (NoGit.Services.SettingsService settings) {
            var boxes = new Gee.HashMap<string, Gtk.Box> ();
            var tracked = new Gee.HashMap<string, ToolbarBuilder> ();

            if (layout.chrome == MainChromeKind.CLASSIC) {
                var box = builder.get_object ("chrome_toolbar_box") as Gtk.Box;
                if (box != null) {
                    var tb = new ToolbarBuilder (builder, box, ToolbarBuilder.classic_slots ());
                    tb.apply (
                        ToolbarLayout.normalize (settings.get_toolbar_layout ("classic"), ToolbarDefaults.CLASSIC),
                        settings.toolbar_show_text
                    );
                    toolbar_builders.add (tb);
                    boxes.set ("classic", box);
                    tracked.set ("classic", tb);
                }
            } else {
                var hist_box = builder.get_object ("std_history_toolbar_box") as Gtk.Box;
                if (hist_box != null) {
                    var tb = new ToolbarBuilder (builder, hist_box, ToolbarBuilder.history_slots ());
                    tb.apply (
                        ToolbarLayout.normalize (
                            settings.get_toolbar_layout ("standard-history"),
                            ToolbarDefaults.STANDARD_HISTORY
                        ),
                        settings.toolbar_show_text
                    );
                    toolbar_builders.add (tb);
                    boxes.set ("standard-history", hist_box);
                    tracked.set ("standard-history", tb);
                }
                var local_box = builder.get_object ("std_local_toolbar_box") as Gtk.Box;
                if (local_box != null) {
                    var tb = new ToolbarBuilder (builder, local_box, ToolbarBuilder.local_slots ());
                    tb.apply (
                        ToolbarLayout.normalize (
                            settings.get_toolbar_layout ("standard-local-files"),
                            ToolbarDefaults.STANDARD_LOCAL_FILES
                        ),
                        settings.toolbar_show_text
                    );
                    toolbar_builders.add (tb);
                    boxes.set ("standard-local-files", local_box);
                    tracked.set ("standard-local-files", tb);
                }
            }

            if (boxes.size == 0) {
                return;
            }

            ToolbarActions.install (window, boxes, settings);

            var tb_refs = new Gee.HashMap<string, WeakObjectRef> ();
            foreach (var entry in tracked.entries) {
                tb_refs.set (entry.key, new WeakObjectRef (entry.value));
            }
            var s_ref = new WeakObjectRef (settings);
            toolbar_settings_ref = s_ref;
            toolbar_settings_handler_id = settings.changed.connect ((key) => {
                var s = s_ref.get_obj () as NoGit.Services.SettingsService;
                if (s == null) {
                    return;
                }
                foreach (var entry in tb_refs.entries) {
                    string tb_key = entry.key;
                    if (key == "toolbar-items-" + tb_key || key == "toolbar-show-text") {
                        var tb = entry.value.get_obj () as ToolbarBuilder;
                        if (tb != null) {
                            tb.apply (
                                ToolbarLayout.normalize (
                                    s.get_toolbar_layout (tb_key),
                                    ToolbarDefaults.for_key (tb_key)
                                ),
                                s.toolbar_show_text
                            );
                        }
                    }
                }
            });
        }

        // ---- Classic: Log ------------------------------------------------------------------------

        private void configure_log () throws GLib.Error {
            models.prepare_log (context.inspect_commit);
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
                Docking.LOG_PROFILE,
                window,
                null,
                true,
                true,
                panel_ctx
            );
        }

        /* The title follows the worktree shown ("repo — repo-login - NoGit (Log)"). */
        private static void bind_window_title (Gtk.Window window, RepositoryStatusViewModel status, string mode) {
            status.title_mode = mode;
            status.bind_property ("window-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
        }

        private static void bind_log_status_bar (
            Gtk.Builder builder,
            Gtk.Window window,
            RepositoryStatusViewModel status,
            GraphPanelViewModel graph,
            FilesPanelViewModel files
        ) {
            bind_window_title (window, status, _("Log"));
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
            int shown_commits = int.max (0, graph.row_count - (graph.working_tree_row () >= 0 ? 1 : 0));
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

        private void configure_working_tree () throws GLib.Error {
            models.prepare_working_tree ();
            var session = context.session;
            bind_wt_status_bar (builder, working_tree_vm, status_vm, session);
            bind_window_title (window, status_vm, _("Working Tree"));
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
                Docking.WORKING_TREE_PROFILE,
                window,
                null,
                true,
                true,
                panel_ctx
            );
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

        private void configure_standard () throws GLib.Error {
            models.prepare_standard ();
            var session = context.session;
            RepoSwitcher.attach (builder, window, repo_switcher_vm);
            if (window_vm == null) {
                return;
            }

            bind_standard_header (builder, window_vm, working_tree_vm);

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
                builder, window, layout.initial_mode_page, dir.get_basename () ?? "",
                hist_ctx, local_ctx, agents_ctx, status_vm
            );
        }

        // ---- Shared Window Installers (called once per non-empty window) -------------------------

        private void install_window_services () {
            var session = context.session;
            var settings = context.services.settings;
            var mode_stack = (layout.chrome == MainChromeKind.STANDARD)
                ? builder.get_object ("main_mode_stack") as Gtk.Stack
                : null;
            string? wt_page = (layout.chrome == MainChromeKind.STANDARD) ? "page_local_files" : null;

            var act_ctx = new ActionContext () {
                window = window,
                session = session,
                services = context.services,
                settings = settings,
                status_vm = status_vm,
                graph = graph_vm,
                branches = branches_vm,
                working_tree = working_tree_vm,
                commit_box = commit_box_vm,
                mode_stack = mode_stack,
                required_page = wt_page
            };
            install_refresh_action (repo_actions, session);
            install_file_tools (window, repo_actions, mode_stack, files_vm, working_tree_vm);
            if (working_tree_vm != null) {
                WorkingTreeActions.install (act_ctx, repo_actions);
            } else {
                install_disabled_index_actions (repo_actions);
            }
            BranchActions.install (act_ctx, repo_actions);
            WorktreeActions.install (act_ctx, repo_actions);
            install_worktree_switcher (builder, window, repo_actions, worktree_switcher_vm,
                                       layout.chrome == MainChromeKind.STANDARD);
            TagAndStashActions.install (act_ctx, repo_actions);
            HistoryActions.install (act_ctx, repo_actions, view_actions);
            CommitActions.install (act_ctx, repo_actions);
            RemoteActions.install (act_ctx, repo_actions);
            SubmoduleActions.install (act_ctx, repo_actions);

            var banner_anchor = (layout.chrome == MainChromeKind.STANDARD)
                ? (Gtk.Widget?) mode_stack
                : (Gtk.Widget?) View.workspace_of (window);
            OperationBanner.attach_before (
                banner_anchor,
                window,
                banner_vm,
                builder.get_object (layout.abort_btn_id) as Gtk.Button
            );
            SubmoduleSyncBanner.attach_before (
                banner_anchor,
                window,
                sync_banner_vm,
                context.services
            );
            if (graph_vm != null) {
                CommitGraphOfferBanner.attach_before (banner_anchor, window, session, graph_vm);
            }
            NetworkStatusBar.attach_after (
                builder.get_object (layout.status_label_id) as Gtk.Widget, status_vm
            );
            if (session.operations != null) {
                OperationFeedback.attach (window, session.operations);
            }
        }

        /*
         * Static on purpose: a lambda created in an instance method captures `this` (the view), and
         * the action keeps the lambda alive for as long as the window. See View's lifecycle rules.
         */
        /* The Standard worktree button, the status chip and Ctrl+Alt+W (`repo.worktree_switcher`). */
        private static void install_worktree_switcher (Gtk.Builder builder, Gtk.Window window,
                                                       GLib.SimpleActionGroup group,
                                                       WorktreeSwitcherViewModel? vm, bool standard) {
            if (vm == null) {
                return;
            }
            string chip = standard ? "standard_worktree_chip" : "chrome_worktree_chip";
            if (standard) {
                WorktreeSwitcher.attach_button (builder, window, vm);
            }
            WorktreeSwitcher.attach_chip (builder, chip, window, vm);
            WorktreeSwitcher.install_action (group, builder,
                                             standard ? new string[] { "standard_worktree_switcher_btn" } : new string[] {},
                                             chip);
        }

        private static void install_refresh_action (GLib.SimpleActionGroup group, NoGit.Services.RepositorySession session) {
            if (group.lookup_action ("refresh") != null) {
                return;
            }
            var act_refresh = new GLib.SimpleAction ("refresh", null);
            var s_ref = new WeakObjectRef (session);
            act_refresh.activate.connect (() => {
                var s = s_ref.get_obj () as NoGit.Services.RepositorySession;
                if (s != null) {
                    s.refresh_now.begin (NoGit.Services.RefreshScope.ALL);
                }
            });
            group.add_action (act_refresh);
        }

        /* Log and bare repositories have no working-tree actions; the index actions stay visible but disabled. */
        private static void install_disabled_index_actions (GLib.SimpleActionGroup group) {
            foreach (unowned string name in new string[] { "stage", "unstage", "discard" }) {
                var act = new GLib.SimpleAction (name, null);
                act.set_enabled (false);
                group.add_action (act);
            }
        }

        private static void install_file_tools (
            Gtk.Window window,
            GLib.SimpleActionGroup group,
            Gtk.Stack? stack,
            FilesPanelViewModel? files,
            WorkingTreeViewModel? wt
        ) {
            var stack_ref = (stack != null) ? new WeakObjectRef (stack) : null;
            var f_ref = (files != null) ? new WeakObjectRef (files) : null;
            var wt_ref = (wt != null) ? new WeakObjectRef (wt) : null;
            ToolActions.install (window, group, () => {
                string page = "";
                if (stack_ref != null) {
                    var st = stack_ref.get_obj () as Gtk.Stack;
                    page = (st != null) ? (st.get_visible_child_name () ?? "") : "";
                }
                bool use_wt = (stack_ref != null) ? (page == "page_local_files") : (f_ref == null);
                if (use_wt) {
                    var w = (wt_ref != null) ? (wt_ref.get_obj () as WorkingTreeViewModel) : null;
                    return (w != null && w.selected != null) ? new FileTarget.from_working_row (w.selected) : null;
                }
                if (stack_ref != null && page != "page_history") {
                    return null;
                }
                var f = (f_ref != null) ? (f_ref.get_obj () as FilesPanelViewModel) : null;
                if (f != null && f.selected != null) {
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
            PanelContext agents_ctx,
            RepositoryStatusViewModel? status = null
        ) throws GLib.Error {
            var mode_workspaces = new Gee.HashMap<string, DockWorkspace> ();

            var hist_mounted = ViewHelpers.mount_dock_workspace (
                builder,
                "std_history_workspace_paned",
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
            wire_standard_mode_switcher (builder, window, mode_workspaces, panels_menu_sec, mode_page, repo_name, status);

            var win_ref = new WeakWindowRef (window);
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
            string? repo_name,
            RepositoryStatusViewModel? status = null
        ) {
            View.set_mode_workspaces_for (window, mode_workspaces);
            var status_ref = status != null ? new WeakObjectRef (status) : null;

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
                            var sv = status_ref != null ? status_ref.get_obj () as RepositoryStatusViewModel : null;
                            if (sv != null) {
                                sv.title_mode = pm.label;
                            } else {
                                w.set_title (pm.title);
                            }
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
                if (status != null) {
                    bind_window_title (window, status, target_meta.label);
                } else {
                    window.set_title (target_meta.title);
                }
                var btn = builder.get_object (target_meta.button_id) as Gtk.ToggleButton;
                if (btn != null) {
                    btn.set_active (true);
                }
            }
            ViewHelpers.activate_mode_workspace (window, mode_workspaces, panels_menu_sec, target_page);
        }

        // ---- Shared helpers & carried navigation state -------------------------------------------

        /** The branches panel's check boxes choose what the graph walks; Recyclable follows Ctrl+R both ways. */
        internal static void link_branch_visibility (BranchesPanelViewModel branches, GraphPanelViewModel graph) {
            graph.set_ref_filter (branches.graph_filter);
            branches.graph_filter.bind_property (
                "recyclable-visible", graph, "show-recyclable",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
            );
        }

        public override bool has_unsaved_edits () {
            return models != null && models.commit_box_vm != null && models.commit_box_vm.amend_message_dirty;
        }

        public override string? unsaved_file_name () {
            var ed = models != null ? models.local_edit_vm : null;
            return (ed != null && ed.is_dirty ()) ? ed.dirty_target_name () : null;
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
