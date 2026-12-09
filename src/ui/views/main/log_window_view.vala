using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Log window: repositories, branches, graph, commit, files, comments and changes panels.
     * Stage 4.3: the repositories and branches panels are bound to view models over the window's
     * repository session; the other panels still show sample data (Stages 4.4–4.5).
     */
    public class LogWindowView : View {
        protected override bool owns_title { get { return true; } }

        public RepositoriesPanelViewModel? repositories_vm { get; private set; }
        public BranchesPanelViewModel? branches_vm { get; private set; }
        public GraphPanelViewModel? graph_vm { get; private set; }
        public CommitDetailsViewModel? details_vm { get; private set; }
        public FilesPanelViewModel? files_vm { get; private set; }
        public ChangesPanelViewModel? changes_vm { get; private set; }
        public RepositoryStatusViewModel? status_vm { get; private set; }
        public OperationBannerViewModel? banner_vm { get; private set; }
        public SubmoduleSyncBannerViewModel? sync_banner_vm { get; private set; }

        protected override void configure () {
            repositories_vm = new RepositoriesPanelViewModel (context.services, context.session);
            branches_vm = new BranchesPanelViewModel (context.session);
            var repos_list = builder.get_object ("log_repos_list") as Gtk.ListView;
            PanelRows.bind_repositories (repos_list, repositories_vm, window, screen_id, true,
                                         builder.get_object ("log_repos_filter") as Gtk.SearchEntry);
            PanelRows.bind_local_branches (builder.get_object ("log_branches_list") as Gtk.ListView,
                                           branches_vm, true);
            graph_vm = new GraphPanelViewModel (context.session, context.services.settings);
            var canvas = builder.get_object ("log_graph_canvas") as Gtk.DrawingArea;
            if (canvas != null) {
                GraphCanvas.attach (canvas, graph_vm);
            }
            GraphCanvas.bind_toolbar (builder.get_object ("log_graph_filter_entry") as Gtk.SearchEntry,
                                      builder.get_object ("log_graph_head_btn") as Gtk.Button, graph_vm);
            link_branch_visibility (branches_vm, graph_vm);

            details_vm = new CommitDetailsViewModel (context.session);
            files_vm = new FilesPanelViewModel ();
            changes_vm = new ChangesPanelViewModel (context.session, context.services.settings);
            bind_commit_panels (builder, graph_vm, details_vm, files_vm, changes_vm, context.inspect_commit);
            install_tools (window, repo_actions, files_vm);
            foreach (unowned string name in new string[] { "stage", "unstage", "discard" }) {
                var act = new GLib.SimpleAction (name, null);
                act.set_enabled (false);
                repo_actions.add_action (act);
            }
            status_vm = new RepositoryStatusViewModel (context.session);
            banner_vm = new OperationBannerViewModel (context.session);
            sync_banner_vm = new SubmoduleSyncBannerViewModel (context.session, context.services.settings);
            BranchActions.install (window, repo_actions, context.session, branches_vm, graph_vm);
            TagAndStashActions.install (window, repo_actions, context.session, branches_vm, graph_vm);
            HistoryActions.install (
                window, repo_actions, view_actions, context.session, context.services.settings, status_vm, graph_vm
            );
            RemoteActions.install (window, repo_actions, context.session, context.services.settings);
            SubmoduleActions.install (window, repo_actions, context.services, context.session);
            OperationBanner.attach_before (
                builder.get_object ("log_workspace_paned") as Gtk.Widget,
                window,
                banner_vm,
                builder.get_object ("log_abort_btn") as Gtk.Button
            );
            SubmoduleSyncBanner.attach_before (
                builder.get_object ("log_workspace_paned") as Gtk.Widget,
                window,
                sync_banner_vm,
                context.services
            );
            CommitGraphOfferBanner.attach_before (
                builder.get_object ("log_workspace_paned") as Gtk.Widget,
                window,
                context.session,
                graph_vm
            );
            NetworkStatusBar.attach_after (builder.get_object ("log_status_activity_label") as Gtk.Widget, status_vm);
            if (context.session.operations != null) {
                OperationFeedback.attach (window, context.session.operations);
            }
            bind_status_bar (builder, window, status_vm, graph_vm, files_vm);
            var ws = configure_log_window (builder, window);
            PanelRows.bind_repos_workspace (repos_list, repositories_vm, ws);
            if (context.session.info.is_bare || context.session.info.work_tree == null) {
                configure_bare_mode (builder, window, repo_actions);
            }
            // After configure: the dock setup renames the changes toolbar title.
            DiffPanes.bind_toolbar (changes_vm,
                                    builder.get_object ("log_changes_title_label") as Gtk.Label,
                                    builder.get_object ("log_diff_unified") as Gtk.ToggleButton,
                                    builder.get_object ("log_diff_side") as Gtk.ToggleButton,
                                    builder.get_object ("log_diff_ignore_ws") as Gtk.ToggleButton,
                                    builder.get_object ("log_diff_prev_btn") as Gtk.Button,
                                    builder.get_object ("log_diff_next_btn") as Gtk.Button);
        }

        private static void bind_commit_panels (Gtk.Builder builder, GraphPanelViewModel graph,
                                                CommitDetailsViewModel details, FilesPanelViewModel files,
                                                ChangesPanelViewModel changes,
                                                NoGit.Core.Commit? initial_override = null) {
            CommitPanels.bind (graph, details, files, changes,
                               builder.get_object ("log_commit_header") as Gtk.Box,
                               builder.get_object ("log_files_list") as Gtk.ListView,
                               builder.get_object ("log_files_filter_entry") as Gtk.SearchEntry,
                               true, initial_override,
                               builder.get_object ("log_files_hidden_label") as Gtk.Label);

            var comments = builder.get_object ("log_comments_list") as Gtk.ListBox;
            if (comments != null) {
                // Review comments need a hosting integration (not part of git); none yet.
                Widgets.clear_listbox (comments);
                var row = new Gtk.ListBoxRow ();
                row.set_child (Widgets.make_label (_("No review comments"), "sg-muted"));
                comments.append (row);
            }

            var left = builder.get_object ("log_diff_left") as Gtk.TextView;
            var right = builder.get_object ("log_diff_right") as Gtk.TextView;
            if (left != null && right != null) {
                DiffPanes.attach (left, right, builder.get_object ("log_diff_ribbon") as Gtk.DrawingArea, changes);
            }
        }

        /* Title, activity, the selected commit's file count and how many commits the graph shows. */
        private static void bind_status_bar (Gtk.Builder builder, Gtk.Window window, RepositoryStatusViewModel status,
                                             GraphPanelViewModel graph, FilesPanelViewModel files) {
            window.set_title (status.title_for (_("Log")));
            var activity = builder.get_object ("log_status_activity_label") as Gtk.Label;
            if (activity != null) {
                status.bind_property ("activity-text", activity, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var count = builder.get_object ("log_status_files_label") as Gtk.Label;
            if (count != null) {
                files.bind_property ("total-count", count, "label", GLib.BindingFlags.SYNC_CREATE, files_text);
            }
            var right = builder.get_object ("log_status_right_label") as Gtk.Label;
            if (right != null) {
                var right_ref = new WeakObjectRef (right);
                var g_ref = new WeakObjectRef (graph);
                var s_ref = new WeakObjectRef (status);
                string repo = status.repo_name;
                graph.rows_changed.connect (() => {
                    update_commit_count (right_ref.get_obj () as Gtk.Label, g_ref.get_obj () as GraphPanelViewModel, s_ref.get_obj () as RepositoryStatusViewModel, repo);
                });
                status.notify["is-sparse-checkout"].connect (() => {
                    update_commit_count (right_ref.get_obj () as Gtk.Label, g_ref.get_obj () as GraphPanelViewModel, s_ref.get_obj () as RepositoryStatusViewModel, repo);
                });
                update_commit_count (right, graph, status, repo);
            }
        }

        private static void update_commit_count (Gtk.Label? label, GraphPanelViewModel? graph, RepositoryStatusViewModel? status, string repo) {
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

        /* R8: bare repositories disable working-tree actions and window switch items with a tooltip. */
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
            var menubar = builder.get_object ("log_menubar") as Gtk.PopoverMenuBar;
            if (menubar != null) {
                var root_menu = builder.get_object ("log_menu_model") as GLib.Menu;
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

        private static bool files_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            uint n = src.get_uint ();
            dst.set_string (ngettext ("%u file", "%u files", n).printf (n));
            return true;
        }

        /* Tool windows open for the selected file of the selected commit. */
        private static void install_tools (Gtk.Window window, GLib.SimpleActionGroup group, FilesPanelViewModel files) {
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

        /* Branches unchecked in the branches panel are left out of the graph. */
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

        protected override void cleanup () {
            if (repositories_vm != null) {
                repositories_vm.dispose_vm ();
                repositories_vm = null;
            }
            if (branches_vm != null) {
                branches_vm.dispose_vm ();
                branches_vm = null;
            }
            if (graph_vm != null) {
                graph_vm.dispose_vm ();
                graph_vm = null;
            }
            if (details_vm != null) {
                details_vm.dispose_vm ();
                details_vm = null;
            }
            if (files_vm != null) {
                files_vm.dispose_vm ();
                files_vm = null;
            }
            if (changes_vm != null) {
                changes_vm.dispose_vm ();
                changes_vm = null;
            }
            if (status_vm != null) {
                status_vm.dispose_vm ();
                status_vm = null;
            }
            if (banner_vm != null) {
                banner_vm.dispose_vm ();
                banner_vm = null;
            }
            if (sync_banner_vm != null) {
                sync_banner_vm.dispose_vm ();
                sync_banner_vm = null;
            }
        }

        internal static DockWorkspace? configure_log_window (
            Gtk.Builder builder,
            Gtk.Window? window = null,
            string? layout_path = null
        ) {

            var mounted = ViewHelpers.mount_dock_workspace (
                builder,
                "log_workspace_paned",
                {
                    new PanelMountEntry ("repositories", "log_panel_repositories"),
                    new PanelMountEntry ("branches", "log_panel_branches"),
                    new PanelMountEntry ("graph", "log_panel_graph"),
                    new PanelMountEntry ("commit", "log_panel_commit"),
                    new PanelMountEntry ("files", "log_panel_files"),
                    new PanelMountEntry ("comments", "log_panel_comments"),
                    new PanelMountEntry ("changes", "log_panel_changes")
                },
                Docking.LOG_PROFILE,
                window,
                layout_path
            );
            if (mounted == null) {
                return null;
            }

            foreach (string pid in new string[] { "repositories", "branches", "commit" }) {
                var panel_w = mounted.panel_widgets.get (pid);
                ViewHelpers.strip_simple_header (panel_w);
                panel_w.add_css_class (
                    (pid == "repositories" || pid == "branches") ? "sg-pane-recessed" : "sg-pane"
                );
            }

            ViewHelpers.convert_to_subtoolbar (builder, "log_graph_toolbar", "log_graph_title_label", null, true);
            ViewHelpers.convert_to_subtoolbar (
                builder,
                "log_changes_toolbar",
                "log_changes_title_label",
                null,   // bound to the changes view model
                false,
                true
            );
            return mounted.workspace;
        }

        public override string? carried_repos_filter () {
            var e = builder.get_object ("log_repos_filter") as Gtk.SearchEntry;
            return e != null ? e.get_text () : null;
        }

        public override void restore_repos_filter (string text) {
            var e = builder.get_object ("log_repos_filter") as Gtk.SearchEntry;
            if (e != null) {
                e.set_text (text);
            }
        }
    }
}
