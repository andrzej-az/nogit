namespace NoGit {

    public class ScreenSpec : GLib.Object {
        public string ui_file { get; private set; }
        public string root_id { get; private set; }
        public string title { get; private set; }
        public string? mode_page { get; private set; }

        public ScreenSpec (string ui_file, string root_id, string title, string? mode_page = null) {
            this.ui_file = ui_file;
            this.root_id = root_id;
            this.title = title;
            this.mode_page = mode_page;
        }
    }

    public delegate void OpenWindowHook (Gtk.Window child);

    internal class OpenWindowHookBox : GLib.Object {
        public OpenWindowHook hook;

        public OpenWindowHookBox (owned OpenWindowHook hook) {
            this.hook = (owned) hook;
        }
    }

    internal class WeakWindowRef : GLib.Object {
        private GLib.WeakRef _ref;

        public WeakWindowRef (Gtk.Window window) {
            _ref = GLib.WeakRef (window);
        }

        public Gtk.Window? get_window () {
            return _ref.get () as Gtk.Window;
        }
    }

    internal class WeakAppRef : GLib.Object {
        private GLib.WeakRef _ref;

        public WeakAppRef (Gtk.Application app) {
            _ref = GLib.WeakRef (app);
        }

        public Gtk.Application? get_app () {
            return _ref.get () as Gtk.Application;
        }
    }

    internal class WeakObjectRef : GLib.Object {
        private GLib.WeakRef _ref;

        public WeakObjectRef (GLib.Object obj) {
            _ref = GLib.WeakRef (obj);
        }

        public GLib.Object? get_obj () {
            return _ref.get ();
        }
    }

    internal class PanelMountEntry : GLib.Object {
        public string panel_id { get; private set; }
        public string object_id { get; private set; }

        public PanelMountEntry (string panel_id, string object_id) {
            this.panel_id = panel_id;
            this.object_id = object_id;
        }
    }

    internal class DockMountResult : GLib.Object {
        public DockWorkspace workspace { get; private set; }
        public Gee.Map<string, Gtk.Widget> panel_widgets { get; private set; }

        public DockMountResult (DockWorkspace workspace, Gee.Map<string, Gtk.Widget> panel_widgets) {
            this.workspace = workspace;
            this.panel_widgets = panel_widgets;
        }
    }

    internal class ModePageMeta : GLib.Object {
        public string page_name { get; private set; }
        public string button_id { get; private set; }
        public string label { get; private set; }
        public string title { get; private set; }

        public ModePageMeta (string page_name, string button_id, string label, string title) {
            this.page_name = page_name;
            this.button_id = button_id;
            this.label = label;
            this.title = title;
        }
    }

    internal class CommitDialogController : GLib.Object {
        private Gtk.ListBox files_list;
        private Gtk.Label count_label;
        private Gtk.TextView message_view;
        private Gtk.Button ok_btn;
        private Gtk.Button push_btn;
        private Gee.ArrayList<Gtk.CheckButton> check_buttons;
        private bool _updating = false;

        public CommitDialogController (
            Gtk.ListBox files_list,
            Gtk.Label count_label,
            Gtk.TextView message_view,
            Gtk.Button ok_btn,
            Gtk.Button push_btn
        ) {
            this.files_list = files_list;
            this.count_label = count_label;
            this.message_view = message_view;
            this.ok_btn = ok_btn;
            this.push_btn = push_btn;
            this.check_buttons = new Gee.ArrayList<Gtk.CheckButton> ();
        }

        public void cleanup () {
            check_buttons.clear ();
        }

        private static void connect_check_toggled (Gtk.CheckButton chk, WeakObjectRef ctrl_ref) {
            chk.toggled.connect (() => {
                var c = ctrl_ref.get_obj () as CommitDialogController;
                if (c != null && !c._updating) {
                    c.update_state ();
                }
            });
        }

        public void populate (Gee.List<CommitDialogFile> files) {
            Widgets.clear_listbox (files_list);
            check_buttons.clear ();
            var self_ref = new WeakObjectRef (this);
            for (int idx = 0; idx < files.size; idx++) {
                var finfo = files.get (idx);
                var row = new Gtk.ListBoxRow ();
                if (idx % 2 == 1) {
                    row.add_css_class ("sg-row-alt");
                }
                var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);

                var chk = new Gtk.CheckButton ();
                chk.set_active (finfo.checked);
                connect_check_toggled (chk, self_ref);
                check_buttons.add (chk);
                box.append (chk);

                string icon_name = (finfo.icon_name != "") ? finfo.icon_name : Widgets.state_icon_name (finfo.state);
                var img = new Gtk.Image.from_icon_name (icon_name);
                img.set_pixel_size (14);
                img.add_css_class ("sg-commit-file-icon");
                box.append (img);

                box.append (Widgets.make_label (
                    finfo.name,
                    null,
                    0.0f,
                    true,
                    Pango.EllipsizeMode.END
                ));
                box.append (Widgets.make_label (
                    finfo.relative_dir,
                    "sg-muted",
                    0.0f,
                    false,
                    Pango.EllipsizeMode.END,
                    false,
                    190
                ));

                row.set_child (box);
                files_list.append (row);
            }
            Widgets.select_row (files_list, 0);
            update_state ();
        }

        public void update_state () {
            int total = check_buttons.size;
            int checked_count = 0;
            foreach (var chk in check_buttons) {
                if (chk.get_active ()) {
                    checked_count++;
                }
            }
            if (checked_count == total) {
                count_label.set_text ("%d files (~%d)".printf (total, total));
            } else {
                count_label.set_text ("%d of %d files selected".printf (checked_count, total));
            }

            Gtk.TextIter start_iter;
            Gtk.TextIter end_iter;
            var buf = message_view.get_buffer ();
            buf.get_bounds (out start_iter, out end_iter);
            bool has_msg = buf.get_text (start_iter, end_iter, false).strip ().length > 0;
            bool can_commit = (checked_count > 0) && has_msg;
            ok_btn.set_sensitive (can_commit);
            push_btn.set_sensitive (can_commit);
        }

        public void set_all_checked (bool active) {
            _updating = true;
            foreach (var chk in check_buttons) {
                chk.set_active (active);
            }
            _updating = false;
            update_state ();
        }

        public void invert_selection () {
            _updating = true;
            foreach (var chk in check_buttons) {
                chk.set_active (!chk.get_active ());
            }
            _updating = false;
            update_state ();
        }
    }

    public class WindowLoader : GLib.Object {

        public const string[] SCREEN_ORDER = {
            "standard_history",
            "standard_local_files",
            "standard_agents",
            "log_window",
            "working_tree_window",
            "conflict_solver",
            "compare_editor",
            "index_editor",
            "blame_window",
            "investigate",
            "agent_window",
            "scoped_git_log",
            "prefs_window",
            "repo_selection_view",
            "welcome_wizard",
            "clone_wizard",
            "repo_settings",
            "stage_view",
            "interactive_rebase",
            "merge_rebase_cherrypick",
            "credential_helper",
            "commit_dialog",
            "add_branch_dialog"
        };

        private static ScreenSpec? _launcher_spec = null;
        private static Gee.Map<string, ScreenSpec>? _screen_registry = null;

        public static ScreenSpec LAUNCHER_SPEC {
            get {
                if (_launcher_spec == null) {
                    _launcher_spec = new ScreenSpec (
                        "launcher_window.ui",
                        "launcher_window",
                        "NoGit GTK 4 UI Suite — Launcher",
                        null
                    );
                }
                return _launcher_spec;
            }
        }

        public static Gee.Map<string, ScreenSpec> SCREEN_REGISTRY {
            get {
                if (_screen_registry == null) {
                    var reg = new Gee.HashMap<string, ScreenSpec> ();
                    reg.set ("standard_history", new ScreenSpec (
                        "main_standard_window.ui",
                        "standard_window",
                        "features-odyssey - NoGit (History)",
                        "page_history"
                    ));
                    reg.set ("standard_local_files", new ScreenSpec (
                        "main_standard_window.ui",
                        "standard_window",
                        "features-odyssey - NoGit (Local Files)",
                        "page_local_files"
                    ));
                    reg.set ("standard_agents", new ScreenSpec (
                        "main_standard_window.ui",
                        "standard_window",
                        "features-odyssey - NoGit (Agents)",
                        "page_agents"
                    ));
                    reg.set ("log_window", new ScreenSpec (
                        "main_log_window.ui",
                        "log_window",
                        "features-odyssey - NoGit (Log)"
                    ));
                    reg.set ("working_tree_window", new ScreenSpec (
                        "main_working_tree_window.ui",
                        "working_tree_window",
                        "working-tree-odyssey - NoGit (Working Tree)"
                    ));
                    reg.set ("conflict_solver", new ScreenSpec (
                        "tool_conflict_solver.ui",
                        "conflict_solver_window",
                        "[README.md] - Conflict Solver"
                    ));
                    reg.set ("compare_editor", new ScreenSpec (
                        "tool_compare_editor.ui",
                        "compare_editor_window",
                        "Compare — propulsion.html"
                    ));
                    reg.set ("index_editor", new ScreenSpec (
                        "tool_index_editor.ui",
                        "index_editor_window",
                        "Index Editor — propulsion.html"
                    ));
                    reg.set ("blame_window", new ScreenSpec (
                        "tool_blame_window.ui",
                        "blame_window",
                        "Blame — propulsion.html"
                    ));
                    reg.set ("investigate", new ScreenSpec (
                        "tool_investigate.ui",
                        "investigate_window",
                        "Investigate — propulsion.html (Blame+Origins)"
                    ));
                    reg.set ("agent_window", new ScreenSpec (
                        "tool_agent_window.ui",
                        "agent_window",
                        "AI Agents — features-odyssey"
                    ));
                    reg.set ("scoped_git_log", new ScreenSpec (
                        "tool_scoped_git_log.ui",
                        "scoped_log_window",
                        "Log — propulsion.html"
                    ));
                    reg.set ("prefs_window", new ScreenSpec (
                        "prefs_window.ui",
                        "preferences_window",
                        "Preferences"
                    ));
                    reg.set ("repo_selection_view", new ScreenSpec (
                        "repo_selection_view.ui",
                        "repo_selection_window",
                        "Select Repository - NoGit"
                    ));
                    reg.set ("welcome_wizard", new ScreenSpec (
                        "welcome_wizard.ui",
                        "welcome_wizard_window",
                        "NoGit Setup"
                    ));
                    reg.set ("clone_wizard", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_clone_wizard",
                        "Clone Repository"
                    ));
                    reg.set ("repo_settings", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_repo_settings",
                        "Repository Settings — features-odyssey"
                    ));
                    reg.set ("stage_view", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_stage_view",
                        "Stage Changes — features-odyssey"
                    ));
                    reg.set ("interactive_rebase", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_interactive_rebase",
                        "Interactive Rebase — feature/2284-keyboard-command-shortcuts"
                    ));
                    reg.set ("merge_rebase_cherrypick", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_merge_rebase_cherrypick",
                        "Merge / Rebase / Cherry-Pick"
                    ));
                    reg.set ("credential_helper", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_credential_helper",
                        "NoGit Credential Helper"
                    ));
                    reg.set ("commit_dialog", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_commit",
                        "Commit"
                    ));
                    reg.set ("add_branch_dialog", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_add_branch",
                        "Add Branch"
                    ));
                    _screen_registry = reg;
                }
                return _screen_registry;
            }
        }

        public static Gtk.Builder? get_builder (Gtk.Window win) {
            return win.get_data<Gtk.Builder> ("sg-builder");
        }

        public static DockWorkspace? get_workspace (Gtk.Window win) {
            return win.get_data<DockWorkspace> ("sg-dock-workspace");
        }

        public static Gee.Map<string, DockWorkspace>? get_mode_workspaces (Gtk.Window win) {
            return win.get_data<Gee.Map<string, DockWorkspace>> ("sg-mode-workspaces");
        }

        public static string? get_screen_id (Gtk.Window win) {
            return win.get_data<string> ("sg-screen-id");
        }

        public static void set_open_window_hook (Gtk.Window win, owned OpenWindowHook? hook) {
            if (hook == null) {
                win.set_data<OpenWindowHookBox?> ("sg-open-window-hook", null);
            } else {
                win.set_data<OpenWindowHookBox> ("sg-open-window-hook", new OpenWindowHookBox ((owned) hook));
            }
        }

        private static OpenWindowHookBox? get_open_window_hook (Gtk.Window win) {
            return win.get_data<OpenWindowHookBox> ("sg-open-window-hook");
        }

        private static void strip_simple_header (Gtk.Widget panel_box) {
            var first = panel_box.get_first_child () as Gtk.Box;
            var box = panel_box as Gtk.Box;
            if (first != null && box != null && first.has_css_class ("sg-panel-header")) {
                box.remove (first);
            }
        }

        private static void convert_to_subtoolbar (
            Gtk.Builder builder,
            string toolbar_id,
            string? title_label_id = null,
            string? new_title = null,
            bool hide_title = true,
            bool mute_title = false
        ) {
            if (title_label_id != null) {
                var title_obj = builder.get_object (title_label_id);
                var title_widget = title_obj as Gtk.Widget;
                var title_lbl = title_obj as Gtk.Label;
                if (hide_title && title_widget != null) {
                    title_widget.set_visible (false);
                } else if (title_lbl != null) {
                    if (new_title != null) {
                        title_lbl.set_text (new_title);
                    }
                    if (mute_title) {
                        title_lbl.add_css_class ("sg-muted");
                    }
                }
            }
            var tb = builder.get_object (toolbar_id) as Gtk.Widget;
            if (tb != null) {
                tb.remove_css_class ("sg-panel-header");
                tb.remove_css_class ("active");
                tb.add_css_class ("sg-toolbar");
                tb.add_css_class ("sg-dock-subtoolbar");
            }
        }

        private static DockMountResult? mount_dock_workspace (
            Gtk.Builder builder,
            string workspace_paned_id,
            PanelMountEntry[] panel_entries,
            DockProfile profile,
            Gtk.Window? window = null,
            string? layout_path = null,
            bool install_actions = true,
            bool attach_close_flush = true
        ) {
            var workspace_paned = builder.get_object (workspace_paned_id) as Gtk.Paned;
            if (workspace_paned == null) {
                return null;
            }
            var main_box = workspace_paned.get_parent () as Gtk.Box;
            if (main_box == null) {
                return null;
            }

            var panel_widgets = new Gee.HashMap<string, Gtk.Widget> ();
            var specs = new Gee.ArrayList<PanelSpec> ();
            foreach (var entry in panel_entries) {
                var widget = builder.get_object (entry.object_id) as Gtk.Widget;
                if (widget == null) {
                    return null;
                }
                string title = profile.panel_titles.get (entry.panel_id);
                panel_widgets.set (entry.panel_id, widget);
                specs.add (new PanelSpec (entry.panel_id, title, widget));
            }

            foreach (var spec in specs) {
                var parent = spec.widget.get_parent ();
                var notebook = (parent != null) ? (parent.get_parent () as Gtk.Notebook) : null;
                if (notebook != null) {
                    int page_num = notebook.page_num (spec.widget);
                    if (page_num >= 0) {
                        notebook.remove_page (page_num);
                    }
                }
                Docking.detach_widget (spec.widget);
                spec.widget.set_size_request (-1, -1);
                spec.widget.set_hexpand (true);
                spec.widget.set_vexpand (true);
            }

            var prev_sibling = workspace_paned.get_prev_sibling ();
            main_box.remove (workspace_paned);

            var workspace = new DockWorkspace (specs, layout_path, profile);
            main_box.insert_child_after (workspace, prev_sibling);

            if (install_actions && window is Gtk.ApplicationWindow) {
                workspace.install_window_actions ((Gtk.ApplicationWindow) window);
            }
            if (attach_close_flush && window != null) {
                workspace.connect_close_flush (window);
                window.set_data<DockWorkspace> ("sg-dock-workspace", workspace);
            }
            return new DockMountResult (workspace, panel_widgets);
        }

        private static void activate_mode_workspace (
            Gtk.Window window,
            Gee.Map<string, DockWorkspace> mode_workspaces,
            GLib.Menu? panels_menu_sec,
            string page_name
        ) {
            if (!mode_workspaces.has_key (page_name)) {
                return;
            }
            var ws = mode_workspaces.get (page_name);
            var active_ws = get_workspace (window);
            var app_win = window as Gtk.ApplicationWindow;
            if (active_ws != null && active_ws != ws && app_win != null) {
                active_ws.uninstall_window_actions (app_win);
            }
            if (app_win != null && active_ws != ws) {
                ws.install_window_actions (app_win);
            }
            window.set_data<DockWorkspace> ("sg-dock-workspace", ws);
            if (panels_menu_sec != null) {
                panels_menu_sec.remove_all ();
                foreach (string pid in ws.profile.panel_order) {
                    panels_menu_sec.append (
                        ws.profile.panel_titles.get (pid),
                        "win.panel_%s".printf (pid)
                    );
                }
            }
        }

        private static void populate_commit_files_list (
            Gtk.ListBox? listbox,
            Gee.List<FileEntry> files,
            int state_width = 74,
            int dir_width_chars = 22,
            bool show_state = true
        ) {
            if (listbox == null) {
                return;
            }
            Widgets.clear_listbox (listbox);
            for (int idx = 0; idx < files.size; idx++) {
                listbox.append (Widgets.make_file_row (
                    files.get (idx),
                    state_width,
                    dir_width_chars,
                    -1,
                    show_state,
                    false,
                    false,
                    (idx % 2 == 1)
                ));
            }
            Widgets.select_row (listbox, 0);
        }

        private static void configure_standard_window (
            Gtk.Builder builder,
            Gtk.Window window,
            string? mode_page
        ) {
            var branch_tree = SampleData.branch_tree ();
            var graph_commits = SampleData.graph_commits ();
            var journal_commits = SampleData.journal_commits ();
            var local_files = SampleData.local_files ();
            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var ribbons = SampleData.propulsion_ribbons ();
            var all_sessions = SampleData.agent_sessions ();

            var feat_sessions = new Gee.ArrayList<AgentSession> ();
            foreach (var s in all_sessions) {
                if (s.repo == "features-odyssey") {
                    feat_sessions.add (s);
                }
            }

            // History page widgets
            Widgets.populate_branch_rows_with_swatches (
                builder.get_object ("standard_history_branches_list") as Gtk.ListBox,
                branch_tree.get ("My History"),
                false
            );

            var all_refs_list = builder.get_object ("standard_history_all_refs_list") as Gtk.ListBox;
            if (all_refs_list != null) {
                Widgets.disable_horizontal_scroll (all_refs_list);
                Widgets.clear_listbox (all_refs_list);
                string[,] ref_groups = {
                    { "Local Branches", "sg-pill-local" },
                    { "origin", "sg-pill-remote" },
                    { "Tags", "sg-pill-tag" },
                    { "Other Refs", "sg-pill-remote" }
                };
                for (int gi = 0; gi < ref_groups.length[0]; gi++) {
                    string gname = ref_groups[gi, 0];
                    string pill_css = ref_groups[gi, 1];
                    if (!branch_tree.has_key (gname)) {
                        continue;
                    }
                    foreach (var entry in branch_tree.get (gname)) {
                        var row = new Gtk.ListBoxRow ();
                        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                        string disp = (entry.mapped_tilde != "") ? entry.mapped_tilde : entry.name;
                        box.append (Widgets.make_label (disp, null, 0.0f, true, Pango.EllipsizeMode.END));
                        if (entry.sha != "") {
                            box.append (Widgets.make_pill (entry.sha, pill_css));
                        }
                        row.set_child (box);
                        all_refs_list.append (row);
                    }
                }
            }

            var stashes_list = builder.get_object ("standard_history_stashes_list") as Gtk.ListBox;
            if (stashes_list != null) {
                Widgets.disable_horizontal_scroll (stashes_list);
                Widgets.clear_listbox (stashes_list);
                foreach (var stash in branch_tree.get ("Stashes")) {
                    var row = new Gtk.ListBoxRow ();
                    row.set_child (Widgets.make_label (stash.name, null, 0.0f, false, Pango.EllipsizeMode.END));
                    stashes_list.append (row);
                }
            }

            var reflog_list = builder.get_object ("standard_history_reflog_list") as Gtk.ListBox;
            if (reflog_list != null) {
                Widgets.disable_horizontal_scroll (reflog_list);
                Widgets.clear_listbox (reflog_list);
                foreach (var item in branch_tree.get ("Reflog")) {
                    var row = new Gtk.ListBoxRow ();
                    var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                    box.append (Widgets.make_pill (item.ref_name, "sg-pill-remote"));
                    box.append (Widgets.make_label (item.action, null, 0.0f, true, Pango.EllipsizeMode.END));
                    row.set_child (box);
                    reflog_list.append (row);
                }
            }

            Widgets.populate_agent_sessions_list (
                builder.get_object ("standard_history_agents_list") as Gtk.ListBox,
                feat_sessions
            );

            Widgets.bind_drawing_area (builder, "standard_graph_canvas", (a, cr, w, h) => {
                Renderers.draw_commit_graph (a, cr, w, h, graph_commits);
            });
            Widgets.populate_commit_header (
                builder.get_object ("standard_history_commit_header") as Gtk.Box,
                graph_commits.get (0)
            );
            populate_commit_files_list (
                builder.get_object ("standard_history_files_list") as Gtk.ListBox,
                graph_commits.get (0).files,
                74,
                -1,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("standard_diff_left") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("standard_diff_right") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            Widgets.bind_drawing_area (builder, "standard_diff_ribbon", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });

            // Local Files page widgets
            var dirs_list = builder.get_object ("standard_local_dirs_list") as Gtk.ListBox;
            if (dirs_list != null) {
                Widgets.clear_listbox (dirs_list);
                var seen_dirs = new Gee.ArrayList<string> ();
                foreach (var f in local_files) {
                    if (!(f.relative_dir in seen_dirs)) {
                        seen_dirs.add (f.relative_dir);
                    }
                }
                foreach (string d in seen_dirs) {
                    var row = new Gtk.ListBoxRow ();
                    var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                    var img = new Gtk.Image.from_icon_name ("sg-folder-symbolic");
                    img.set_pixel_size (14);
                    box.append (img);
                    box.append (Widgets.make_label ((d == ".") ? ". (features-odyssey)" : d));
                    row.set_child (box);
                    dirs_list.append (row);
                }
                Widgets.select_row (dirs_list, 0);
            }

            var unstaged = new Gee.ArrayList<FileEntry> ();
            var staged = new Gee.ArrayList<FileEntry> ();
            foreach (var f in local_files) {
                if (f.staged) {
                    staged.add (f);
                } else {
                    unstaged.add (f);
                }
            }

            populate_commit_files_list (
                builder.get_object ("standard_local_files_list") as Gtk.ListBox,
                unstaged
            );
            populate_commit_files_list (
                builder.get_object ("standard_local_staged_list") as Gtk.ListBox,
                staged
            );

            var commit_tv = builder.get_object ("standard_local_commit_text") as Gtk.TextView;
            if (commit_tv != null) {
                commit_tv.get_buffer ().set_text (graph_commits.get (0).message, -1);
            }

            Widgets.bind_drawing_area (builder, "standard_mini_graph", (a, cr, w, h) => {
                Renderers.draw_journal_graph (a, cr, w, h, journal_commits);
            });
            Widgets.populate_diff_side (
                builder.get_object ("standard_local_diff_left") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("standard_local_diff_right") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            Widgets.bind_drawing_area (builder, "standard_local_diff_ribbon", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });

            // Agents page widgets
            Widgets.populate_agent_sessions_list (
                builder.get_object ("standard_agents_list") as Gtk.ListBox,
                feat_sessions
            );
            if (feat_sessions.size > 0) {
                Widgets.populate_agent_log_box (
                    builder.get_object ("standard_agents_log_box") as Gtk.Box,
                    feat_sessions.get (0)
                );
            }
            var prompt_tv = builder.get_object ("standard_agents_prompt_view") as Gtk.TextView;
            if (prompt_tv != null) {
                prompt_tv.get_buffer ().set_text (
                    "Verify keyboard accessibility hints across propulsion.html and README.md...",
                    -1
                );
            }

            // Dock workspaces for all 3 StandardWindow modes
            var mode_workspaces = new Gee.HashMap<string, DockWorkspace> ();

            var hist_mounted = mount_dock_workspace (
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
                false
            );
            if (hist_mounted != null) {
                mode_workspaces.set ("page_history", hist_mounted.workspace);
                hist_mounted.panel_widgets.get ("sidebar").add_css_class ("sg-pane-recessed");
                strip_simple_header (hist_mounted.panel_widgets.get ("commit"));
                hist_mounted.panel_widgets.get ("commit").add_css_class ("sg-pane");
                hist_mounted.panel_widgets.get ("graph").add_css_class ("sg-pane");
                hist_mounted.panel_widgets.get ("files").add_css_class ("sg-pane");
                hist_mounted.panel_widgets.get ("changes").add_css_class ("sg-pane");
                convert_to_subtoolbar (builder, "std_history_graph_toolbar", "std_history_graph_title_label", null, true);
                convert_to_subtoolbar (builder, "std_history_files_toolbar", "std_history_files_title_label", null, true);
                convert_to_subtoolbar (
                    builder,
                    "std_history_changes_toolbar",
                    "std_history_changes_title_label",
                    "propulsion.html",
                    false
                );
            }

            var local_mounted = mount_dock_workspace (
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
                strip_simple_header (local_mounted.panel_widgets.get ("directories"));
                local_mounted.panel_widgets.get ("directories").add_css_class ("sg-pane-recessed");
                strip_simple_header (local_mounted.panel_widgets.get ("recent_commits"));
                local_mounted.panel_widgets.get ("recent_commits").add_css_class ("sg-pane");
                local_mounted.panel_widgets.get ("files").add_css_class ("sg-pane");
                local_mounted.panel_widgets.get ("commit").add_css_class ("sg-pane");
                local_mounted.panel_widgets.get ("changes").add_css_class ("sg-pane");
                convert_to_subtoolbar (builder, "std_local_files_toolbar", "std_local_files_title_label", null, true);
                convert_to_subtoolbar (builder, "std_local_commit_toolbar", null, null, false);
                convert_to_subtoolbar (
                    builder,
                    "std_local_changes_toolbar",
                    "std_local_changes_title_label",
                    "propulsion.html (EOL: Unix)",
                    false
                );
            }

            var agents_mounted = mount_dock_workspace (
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
                convert_to_subtoolbar (builder, "std_agents_conversation_toolbar", null, null, false);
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
            window.set_data<Gee.Map<string, DockWorkspace>> ("sg-mode-workspaces", mode_workspaces);

            var win_ref = new WeakWindowRef (window);
            window.close_request.connect (() => {
                var w = win_ref.get_window ();
                var mw = (w != null) ? get_mode_workspaces (w) : null;
                if (mw != null) {
                    foreach (var ws in mw.values) {
                        if (ws.has_pending_save) {
                            ws.flush_save ();
                        }
                    }
                }
                return false;
            });

            var stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            var status_lbl = builder.get_object ("standard_status_label") as Gtk.Label;
            ModePageMeta[] pages = {
                new ModePageMeta (
                    "page_local_files",
                    "standard_mode_local_files_btn",
                    "Local Files",
                    "features-odyssey - NoGit (Local Files)"
                ),
                new ModePageMeta (
                    "page_history",
                    "standard_mode_history_btn",
                    "History",
                    "features-odyssey - NoGit (History)"
                ),
                new ModePageMeta (
                    "page_agents",
                    "standard_mode_agents_btn",
                    "Agents",
                    "features-odyssey - NoGit (Agents)"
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
                var status_ref = (status_lbl != null) ? new WeakObjectRef (status_lbl) : null;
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
                            var lbl = (status_ref != null) ? (status_ref.get_obj () as Gtk.Label) : null;
                            if (lbl != null) {
                                lbl.set_text ("Ready · %s mode".printf (pm.label));
                            }
                            if (w != null) {
                                var mw = get_mode_workspaces (w);
                                var menu = (menu_ref != null) ? (menu_ref.get_obj () as GLib.Menu) : null;
                                if (mw != null) {
                                    activate_mode_workspace (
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
                    var target_btn = builder.get_object (target_meta.button_id) as Gtk.ToggleButton;
                    if (target_btn != null) {
                        target_btn.set_active (true);
                    }
                }
                activate_mode_workspace (
                    window,
                    mode_workspaces,
                    panels_menu_sec,
                    target_page
                );
            }

            var act_map = window as GLib.ActionMap;
            if (act_map != null && act_map.lookup_action ("add_branch") == null) {
                var win_add_branch = new GLib.SimpleAction ("add_branch", null);
                win_add_branch.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        open_add_branch_dialog (w);
                    }
                });
                act_map.add_action (win_add_branch);
            }
            var app = window.get_application ();
            if (app != null) {
                register_app_actions (app);
            }
            var add_branch_btn = builder.get_object ("std_btn_add_branch") as Gtk.Button;
            if (add_branch_btn != null) {
                add_branch_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        open_add_branch_dialog (w);
                    }
                });
            }
        }

        private static DockWorkspace? configure_log_window (
            Gtk.Builder builder,
            Gtk.Window? window = null,
            string? layout_path = null
        ) {
            var repos = SampleData.repositories ();
            var sub_repos = new Gee.ArrayList<RepoEntry> ();
            for (int i = 0; i < int.min (4, repos.size); i++) {
                sub_repos.add (repos.get (i));
            }
            Widgets.populate_repo_list (
                builder.get_object ("log_repos_list") as Gtk.ListBox,
                sub_repos,
                "features-odyssey"
            );

            var branch_tree = SampleData.branch_tree ();
            var extra = new Gee.ArrayList<ExtraBranchRow> ();
            extra.add (new ExtraBranchRow ("Recyclable Commits (2)", null, false));
            Widgets.populate_branch_rows_with_swatches (
                builder.get_object ("log_branches_list") as Gtk.ListBox,
                branch_tree.get ("Local Branches"),
                true,
                extra
            );

            var graph_commits = SampleData.graph_commits ();
            Widgets.bind_drawing_area (builder, "log_graph_canvas", (a, cr, w, h) => {
                Renderers.draw_commit_graph (a, cr, w, h, graph_commits);
            });
            Widgets.populate_commit_header (
                builder.get_object ("log_commit_header") as Gtk.Box,
                graph_commits.get (0),
                false
            );
            populate_commit_files_list (
                builder.get_object ("log_files_list") as Gtk.ListBox,
                graph_commits.get (0).files
            );

            var comments_list = builder.get_object ("log_comments_list") as Gtk.ListBox;
            if (comments_list != null) {
                Widgets.clear_listbox (comments_list);
                string[,] comments = {
                    {
                        "PR #419 · Review Comment (Maya Singh)",
                        "Verified Ctrl+Shift+P shortcut aria-hint on HIL console bench."
                    },
                    {
                        "PR #419 · CI Gate (Odyssey HIL Bench)",
                        "All 14 keyboard shortcut checks and throttle step transitions passed."
                    }
                };
                for (int i = 0; i < comments.length[0]; i++) {
                    var row = new Gtk.ListBoxRow ();
                    var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
                    col.append (Widgets.make_label (comments[i, 0]));
                    col.append (Widgets.make_label (comments[i, 1], "sg-muted", 0.0f, false, null, true));
                    row.set_child (col);
                    comments_list.append (row);
                }
            }

            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var ribbons = SampleData.propulsion_ribbons ();
            Widgets.populate_diff_side (
                builder.get_object ("log_diff_left") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("log_diff_right") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            Widgets.bind_drawing_area (builder, "log_diff_ribbon", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });

            var mounted = mount_dock_workspace (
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
                strip_simple_header (panel_w);
                panel_w.add_css_class (
                    (pid == "repositories" || pid == "branches") ? "sg-pane-recessed" : "sg-pane"
                );
            }

            convert_to_subtoolbar (builder, "log_graph_toolbar", "log_graph_title_label", null, true);
            convert_to_subtoolbar (
                builder,
                "log_changes_toolbar",
                "log_changes_title_label",
                "propulsion.html (Modified)",
                false,
                true
            );
            return mounted.workspace;
        }

        private static DockWorkspace? configure_working_tree_window (
            Gtk.Builder builder,
            Gtk.Window? window = null,
            string? layout_path = null
        ) {
            var repos = SampleData.repositories ();
            var sub_repos = new Gee.ArrayList<RepoEntry> ();
            for (int i = 0; i < int.min (4, repos.size); i++) {
                sub_repos.add (repos.get (i));
            }
            Widgets.populate_repo_list (
                builder.get_object ("wt_repos_list") as Gtk.ListBox,
                sub_repos,
                "working-tree-odyssey",
                false
            );

            var branch_tree = SampleData.branch_tree ();
            var extra = new Gee.ArrayList<ExtraBranchRow> ();
            extra.add (new ExtraBranchRow ("origin (%d)".printf (branch_tree.get ("origin").size)));
            extra.add (new ExtraBranchRow ("Tags (%d)".printf (branch_tree.get ("Tags").size)));
            Widgets.populate_branch_rows_with_swatches (
                builder.get_object ("wt_branches_list") as Gtk.ListBox,
                branch_tree.get ("Local Branches"),
                false,
                extra
            );

            var unstaged = new Gee.ArrayList<FileEntry> ();
            var staged = new Gee.ArrayList<FileEntry> ();
            foreach (var f in SampleData.local_files ()) {
                if (f.staged) {
                    staged.add (f);
                } else {
                    unstaged.add (f);
                }
            }

            populate_commit_files_list (builder.get_object ("wt_unstaged_list") as Gtk.ListBox, unstaged);
            populate_commit_files_list (builder.get_object ("wt_staged_list") as Gtk.ListBox, staged);

            var wt_commit_tv = builder.get_object ("wt_commit_text") as Gtk.TextView;
            if (wt_commit_tv != null) {
                wt_commit_tv.get_buffer ().set_text (
                    "Document keyboard safeguards and refine throttle preset review",
                    -1
                );
            }

            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var ribbons = SampleData.propulsion_ribbons ();
            var journal_commits = SampleData.journal_commits ();

            Widgets.populate_diff_side (
                builder.get_object ("wt_diff_left") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("wt_diff_right") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            var wt_diff_da = Widgets.bind_drawing_area (builder, "wt_diff_ribbon", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });
            if (wt_diff_da != null) {
                wt_diff_da.set_content_height (48);
            }
            var journal_da = Widgets.bind_drawing_area (builder, "wt_journal_canvas", (a, cr, w, h) => {
                Renderers.draw_journal_graph (a, cr, w, h, journal_commits);
            });
            if (journal_da != null) {
                journal_da.set_content_height (int.max (180, journal_commits.size * 26));
            }

            var mounted = mount_dock_workspace (
                builder,
                "wt_workspace_paned",
                {
                    new PanelMountEntry ("repositories", "wt_panel_repositories"),
                    new PanelMountEntry ("branches", "wt_panel_branches"),
                    new PanelMountEntry ("files", "wt_panel_files"),
                    new PanelMountEntry ("commit", "wt_panel_commit"),
                    new PanelMountEntry ("changes", "wt_panel_changes"),
                    new PanelMountEntry ("journal", "wt_panel_journal")
                },
                Docking.WORKING_TREE_PROFILE,
                window,
                layout_path
            );
            if (mounted == null) {
                return null;
            }

            foreach (string pid in new string[] { "repositories", "branches" }) {
                var panel_w = mounted.panel_widgets.get (pid);
                strip_simple_header (panel_w);
                panel_w.add_css_class ("sg-pane-recessed");
            }
            foreach (string pid in new string[] { "files", "commit", "changes", "journal" }) {
                mounted.panel_widgets.get (pid).add_css_class ("sg-pane");
            }

            convert_to_subtoolbar (builder, "wt_files_toolbar", "wt_files_title_label", null, true);
            convert_to_subtoolbar (builder, "wt_commit_toolbar", "wt_commit_title_label", null, true);
            convert_to_subtoolbar (
                builder,
                "wt_changes_toolbar",
                "wt_changes_title_label",
                "Index vs. Working Tree (EOL: Unix)",
                false,
                true
            );
            convert_to_subtoolbar (builder, "wt_journal_toolbar", "wt_journal_title_label", null, true);

            if (window != null) {
                var act_map = window as GLib.ActionMap;
                if (act_map != null && act_map.lookup_action ("commit") == null) {
                    var win_ref = new WeakWindowRef (window);
                    var win_commit = new GLib.SimpleAction ("commit", null);
                    win_commit.activate.connect (() => {
                        var w = win_ref.get_window ();
                        if (w != null) {
                            open_commit_dialog (w);
                        }
                    });
                    act_map.add_action (win_commit);
                }
                var app = window.get_application ();
                if (app != null) {
                    register_app_actions (app);
                }
            }
            return mounted.workspace;
        }

        private class ConflictViewHandler : GLib.Object {
            private GLib.WeakRef _ours_col;
            private GLib.WeakRef _working_col;
            private GLib.WeakRef _theirs_col;
            private GLib.WeakRef _size_group;
            private GLib.WeakRef _btn_lm;
            private GLib.WeakRef _btn_all;
            private GLib.WeakRef _btn_mr;
            private GLib.WeakRef _btn_mb;
            private GLib.WeakRef _workspace_hbox;
            private GLib.WeakRef _vpaned;
            private GLib.WeakRef _bottom_slot;
            private GLib.WeakRef _rib_l_box;
            private GLib.WeakRef _rib_r_box;

            public ConflictViewHandler (
                Gtk.Widget ours_col,
                Gtk.Widget working_col,
                Gtk.Widget theirs_col,
                Gtk.SizeGroup? size_group,
                Gtk.ToggleButton btn_lm,
                Gtk.ToggleButton btn_all,
                Gtk.ToggleButton btn_mr,
                Gtk.ToggleButton btn_mb,
                Gtk.Box workspace_hbox,
                Gtk.Paned vpaned,
                Gtk.Box bottom_slot,
                Gtk.Widget? rib_l_box,
                Gtk.Widget? rib_r_box
            ) {
                _ours_col = GLib.WeakRef (ours_col);
                _working_col = GLib.WeakRef (working_col);
                _theirs_col = GLib.WeakRef (theirs_col);
                _size_group = GLib.WeakRef (size_group);
                _btn_lm = GLib.WeakRef (btn_lm);
                _btn_all = GLib.WeakRef (btn_all);
                _btn_mr = GLib.WeakRef (btn_mr);
                _btn_mb = GLib.WeakRef (btn_mb);
                _workspace_hbox = GLib.WeakRef (workspace_hbox);
                _vpaned = GLib.WeakRef (vpaned);
                _bottom_slot = GLib.WeakRef (bottom_slot);
                _rib_l_box = GLib.WeakRef (rib_l_box);
                _rib_r_box = GLib.WeakRef (rib_r_box);
            }

            public void on_toggled (Gtk.ToggleButton toggle) {
                if (!toggle.get_active ()) {
                    return;
                }
                var ours_col = _ours_col.get () as Gtk.Widget;
                var working_col = _working_col.get () as Gtk.Widget;
                var theirs_col = _theirs_col.get () as Gtk.Widget;
                var size_group = _size_group.get () as Gtk.SizeGroup;
                var btn_lm = _btn_lm.get () as Gtk.ToggleButton;
                var btn_all = _btn_all.get () as Gtk.ToggleButton;
                var btn_mr = _btn_mr.get () as Gtk.ToggleButton;
                var btn_mb = _btn_mb.get () as Gtk.ToggleButton;
                var workspace_hbox = _workspace_hbox.get () as Gtk.Box;
                var vpaned = _vpaned.get () as Gtk.Paned;
                var bottom_slot = _bottom_slot.get () as Gtk.Box;
                var rib_l_box = _rib_l_box.get () as Gtk.Widget;
                var rib_r_box = _rib_r_box.get () as Gtk.Widget;

                if (ours_col == null || working_col == null || theirs_col == null ||
                    btn_lm == null || btn_all == null || btn_mr == null || btn_mb == null ||
                    workspace_hbox == null || vpaned == null || bottom_slot == null) {
                    return;
                }

                if (btn_mb.get_active ()) {
                    if (working_col.get_parent () != bottom_slot) {
                        if (size_group != null) {
                            size_group.remove_widget (working_col);
                        }
                        if (working_col.get_parent () == workspace_hbox) {
                            workspace_hbox.remove (working_col);
                        }
                        bottom_slot.append (working_col);
                        bottom_slot.set_visible (true);
                        int total_h = vpaned.get_height ();
                        vpaned.set_position ((total_h > 100) ? total_h / 2 : 315);
                    }
                    ours_col.set_visible (true);
                    theirs_col.set_visible (true);
                    working_col.set_visible (true);
                    if (rib_l_box != null) {
                        rib_l_box.set_visible (false);
                    }
                    if (rib_r_box != null) {
                        rib_r_box.set_visible (false);
                    }
                    return;
                }

                if (working_col.get_parent () != workspace_hbox) {
                    if (working_col.get_parent () == bottom_slot) {
                        bottom_slot.remove (working_col);
                    }
                    bottom_slot.set_visible (false);
                    var anchor = (rib_l_box != null) ? rib_l_box : ours_col;
                    workspace_hbox.insert_child_after (working_col, anchor);
                    if (size_group != null) {
                        size_group.add_widget (working_col);
                    }
                }

                bool show_left = btn_all.get_active () || btn_lm.get_active ();
                bool show_right = btn_all.get_active () || btn_mr.get_active ();
                ours_col.set_visible (show_left);
                working_col.set_visible (true);
                theirs_col.set_visible (show_right);
                if (rib_l_box != null) {
                    rib_l_box.set_visible (show_left);
                }
                if (rib_r_box != null) {
                    rib_r_box.set_visible (show_right);
                }
            }
        }

        private static void configure_conflict_solver (Gtk.Builder builder) {
            var conflict = SampleData.conflict_panes ();
            Widgets.populate_diff_side (
                builder.get_object ("conflict_ours_view") as Gtk.TextView,
                conflict.ours.lines
            );
            Widgets.populate_diff_side (
                builder.get_object ("conflict_working_view") as Gtk.TextView,
                conflict.working.lines
            );
            Widgets.populate_diff_side (
                builder.get_object ("conflict_theirs_view") as Gtk.TextView,
                conflict.theirs.lines
            );

            var left_ribbons = SampleData.conflict_left_ribbons ();
            var right_ribbons = SampleData.conflict_right_ribbons ();
            var markers = SampleData.conflict_overview_markers ();

            var rib_l = Widgets.bind_drawing_area (builder, "conflict_ribbon_left", (a, cr, w, h) => {
                Renderers.draw_conflict_ribbons (a, cr, w, h, left_ribbons);
            });
            var rib_r = Widgets.bind_drawing_area (builder, "conflict_ribbon_right", (a, cr, w, h) => {
                Renderers.draw_conflict_ribbons (a, cr, w, h, right_ribbons);
            });
            Widgets.bind_drawing_area (builder, "conflict_overview_stripe", (a, cr, w, h) => {
                Renderers.draw_overview_stripe (a, cr, w, h, markers);
            });

            var ours_col = builder.get_object ("conflict_ours_col") as Gtk.Widget;
            var working_col = builder.get_object ("conflict_working_col") as Gtk.Widget;
            var theirs_col = builder.get_object ("conflict_theirs_col") as Gtk.Widget;
            var size_group = builder.get_object ("conflict_pane_width_group") as Gtk.SizeGroup;
            var btn_lm = builder.get_object ("conflict_view_left_merge") as Gtk.ToggleButton;
            var btn_all = builder.get_object ("conflict_view_all") as Gtk.ToggleButton;
            var btn_mr = builder.get_object ("conflict_view_merge_right") as Gtk.ToggleButton;
            var btn_mb = builder.get_object ("conflict_view_merge_below") as Gtk.ToggleButton;

            if (ours_col == null || working_col == null || theirs_col == null ||
                btn_lm == null || btn_all == null || btn_mr == null || btn_mb == null) {
                return;
            }

            var workspace_hbox = ours_col.get_parent () as Gtk.Box;
            var main_vbox = (workspace_hbox != null) ? (workspace_hbox.get_parent () as Gtk.Box) : null;
            if (workspace_hbox == null || main_vbox == null) {
                return;
            }

            var rib_l_box = (rib_l != null) ? rib_l.get_parent () : null;
            var rib_r_box = (rib_r != null) ? rib_r.get_parent () : null;

            var vpaned = new Gtk.Paned (Gtk.Orientation.VERTICAL);
            vpaned.set_vexpand (true);
            vpaned.set_hexpand (true);
            vpaned.set_resize_start_child (true);
            vpaned.set_shrink_start_child (false);
            vpaned.set_resize_end_child (true);
            vpaned.set_shrink_end_child (false);

            var bottom_slot = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            bottom_slot.set_vexpand (true);
            bottom_slot.set_hexpand (true);
            bottom_slot.set_visible (false);

            var prev_sibling = workspace_hbox.get_prev_sibling ();
            main_vbox.remove (workspace_hbox);
            vpaned.set_start_child (workspace_hbox);
            vpaned.set_end_child (bottom_slot);
            main_vbox.insert_child_after (vpaned, prev_sibling);

            var handler = new ConflictViewHandler (
                ours_col,
                working_col,
                theirs_col,
                size_group,
                btn_lm,
                btn_all,
                btn_mr,
                btn_mb,
                workspace_hbox,
                vpaned,
                bottom_slot,
                rib_l_box,
                rib_r_box
            );
            Gtk.ToggleButton[] toggles = { btn_lm, btn_all, btn_mr, btn_mb };
            foreach (var toggle in toggles) {
                var t_ref = new WeakObjectRef (toggle);
                toggle.toggled.connect (() => {
                    var t = t_ref.get_obj () as Gtk.ToggleButton;
                    if (t != null) {
                        handler.on_toggled (t);
                    }
                });
            }
        }

        private static void configure_compare_editor (Gtk.Builder builder) {
            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var markers = SampleData.propulsion_overview_markers ();
            var ribbons = SampleData.propulsion_ribbons ();

            Widgets.populate_diff_side (
                builder.get_object ("compare_left_view") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("compare_right_view") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            Widgets.bind_drawing_area (builder, "compare_stripe_left", (a, cr, w, h) => {
                Renderers.draw_overview_stripe (a, cr, w, h, markers);
            });
            Widgets.bind_drawing_area (builder, "compare_stripe_right", (a, cr, w, h) => {
                Renderers.draw_overview_stripe (a, cr, w, h, markers);
            });
            Widgets.bind_drawing_area (builder, "compare_ribbon_center", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });

            var find_toggle = builder.get_object ("compare_find_toggle") as Gtk.ToggleButton;
            var find_bar = builder.get_object ("compare_find_bar") as Gtk.Widget;
            if (find_toggle != null && find_bar != null) {
                var toggle_ref = new WeakObjectRef (find_toggle);
                var bar_ref = new WeakObjectRef (find_bar);
                find_toggle.toggled.connect (() => {
                    var t = toggle_ref.get_obj () as Gtk.ToggleButton;
                    var b = bar_ref.get_obj () as Gtk.Widget;
                    if (t != null && b != null) {
                        b.set_visible (t.get_active ());
                    }
                });
            }
        }

        private static void configure_index_editor (Gtk.Builder builder) {
            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var staged_lines = new Gee.ArrayList<DiffLine> ();
            var wt_lines = new Gee.ArrayList<DiffLine> ();

            for (int i = 0; i < diff_right.size; i++) {
                var item = diff_right.get (i);
                if (item.kind == "added") {
                    staged_lines.add (new DiffLine (item.line_no, "empty", ""));
                    wt_lines.add (new DiffLine (item.line_no, item.kind, item.text));
                } else if (item.kind == "modified") {
                    staged_lines.add (new DiffLine (item.line_no, item.kind, item.text));
                    wt_lines.add (new DiffLine (item.line_no, "normal", item.text));
                } else {
                    if (i < diff_left.size) {
                        var l = diff_left.get (i);
                        staged_lines.add (new DiffLine (l.line_no, l.kind, l.text));
                    } else {
                        staged_lines.add (new DiffLine (item.line_no, item.kind, item.text));
                    }
                    wt_lines.add (new DiffLine (item.line_no, item.kind, item.text));
                }
            }

            var left_ribbons = SampleData.index_left_ribbons ();
            var right_ribbons = SampleData.index_right_ribbons ();

            Widgets.populate_diff_side (
                builder.get_object ("index_head_view") as Gtk.TextView,
                diff_left,
                staged_lines,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("index_staged_view") as Gtk.TextView,
                staged_lines,
                diff_left,
                true
            );
            Widgets.populate_diff_side (
                builder.get_object ("index_wt_view") as Gtk.TextView,
                wt_lines,
                staged_lines,
                true
            );
            Widgets.bind_drawing_area (builder, "index_ribbon_left", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, left_ribbons);
            });
            Widgets.bind_drawing_area (builder, "index_ribbon_right", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, right_ribbons);
            });
        }

        private static void configure_blame_window (Gtk.Builder builder) {
            var blame_lines = SampleData.blame_lines ();
            var info_list = builder.get_object ("blame_info_list") as Gtk.ListBox;
            if (info_list != null) {
                Widgets.clear_listbox (info_list);
                int sel_idx = 0;
                for (int idx = 0; idx < blame_lines.size; idx++) {
                    var line = blame_lines.get (idx);
                    if (line.line_no == 4) {
                        sel_idx = idx;
                    }
                    var row = new Gtk.ListBoxRow ();
                    if (idx % 2 == 1) {
                        row.add_css_class ("sg-row-alt");
                    }
                    var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                    bool is_head_sha = (line.sha == "4e1167f1");

                    if (line.line_no == 4) {
                        box.append (Widgets.make_pill (line.sha, "sg-pill-head", 74));
                    } else if (is_head_sha) {
                        box.append (Widgets.make_pill (line.sha, "sg-badge-ahead", 74));
                    } else {
                        box.append (Widgets.make_label (line.sha, "sg-secondary", 0.0f, false, null, false, 74));
                    }

                    if (is_head_sha) {
                        box.append (Widgets.make_pill (line.status, "sg-badge-ahead", 44));
                    } else {
                        box.append (Widgets.make_label (
                            line.status,
                            (line.status == "M") ? "sg-secondary" : "sg-muted",
                            0.0f,
                            false,
                            null,
                            false,
                            44
                        ));
                    }

                    box.append (Widgets.make_label (line.author, null, 0.0f, true, Pango.EllipsizeMode.END));

                    if (is_head_sha) {
                        var date_wrap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                        date_wrap.set_size_request (40, -1);
                        date_wrap.set_valign (Gtk.Align.CENTER);
                        var date_pill = Widgets.make_label (line.date, "sg-badge-ahead", 0.0f, true);
                        date_pill.set_halign (Gtk.Align.END);
                        date_pill.set_valign (Gtk.Align.CENTER);
                        date_wrap.append (date_pill);
                        box.append (date_wrap);
                    } else {
                        box.append (Widgets.make_label (line.date, "sg-muted", 1.0f, false, null, false, 40));
                    }

                    box.append (Widgets.make_label (line.line_no.to_string (), "sg-muted", 1.0f, false, null, false, 36));
                    row.set_child (box);
                    info_list.append (row);
                }
                Widgets.select_row (info_list, sel_idx);
            }

            Widgets.populate_blame_code_view (
                builder.get_object ("blame_code_view") as Gtk.TextView,
                blame_lines,
                false
            );

            var line_hist = builder.get_object ("blame_line_history_list") as Gtk.ListBox;
            if (line_hist != null) {
                Widgets.clear_listbox (line_hist);
                string[,] revisions = {
                    {
                        "4e1167f1",
                        "sg-pill-head",
                        "Today 14:22",
                        "Stuart Corrans",
                        "+ <span class=\"badge shortcut\" data-shortcut=\"Ctrl+Shift+P\">Preset Mode</span> — Bind Ctrl+Shift+P"
                    },
                    {
                        "21d0c4a7",
                        "sg-pill-local",
                        "11d ago",
                        "Daria Novak",
                        "~ <span class=\"badge\">Manual Mode</span> — Archive legacy controls.html markup"
                    },
                    {
                        "01c9d311",
                        "sg-pill-remote",
                        "21d ago",
                        "Stuart Corrans",
                        "+ <span class=\"mode-pill\">Manual</span> — Initialize Odyssey flight console propulsion module"
                    }
                };
                for (int idx = 0; idx < revisions.length[0]; idx++) {
                    var row = new Gtk.ListBoxRow ();
                    if (idx % 2 == 1) {
                        row.add_css_class ("sg-row-alt");
                    }
                    var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                    box.append (Widgets.make_pill (revisions[idx, 0], revisions[idx, 1], 88));
                    box.append (Widgets.make_label (
                        revisions[idx, 2],
                        (idx == 0) ? "sg-secondary" : "sg-muted",
                        0.0f,
                        false,
                        null,
                        false,
                        100
                    ));
                    box.append (Widgets.make_label (
                        revisions[idx, 3],
                        (idx > 0) ? "sg-secondary" : null,
                        0.0f,
                        false,
                        null,
                        false,
                        130
                    ));
                    box.append (Widgets.make_label (revisions[idx, 4], null, 0.0f, true, Pango.EllipsizeMode.END));
                    row.set_child (box);
                    line_hist.append (row);
                }
                Widgets.select_row (line_hist, 0);
            }
        }

        private static string prefix_lines (string prefix, string text) {
            var sb = new StringBuilder ();
            string[] lines = text.split ("\n");
            for (int i = 0; i < lines.length; i++) {
                if (i > 0) {
                    sb.append_c ('\n');
                }
                sb.append (prefix);
                sb.append (lines[i]);
            }
            return sb.str;
        }

        private static void configure_investigate_window (Gtk.Builder builder) {
            var nav_commits = SampleData.investigate_nav_commits ();
            Widgets.bind_drawing_area (builder, "investigate_nav_canvas", (a, cr, w, h) => {
                Renderers.draw_commit_graph (a, cr, w, h, nav_commits);
            });
            Widgets.populate_blame_code_view (
                builder.get_object ("investigate_blame_view") as Gtk.TextView,
                SampleData.blame_lines (),
                true
            );

            var candidates = SampleData.investigate_candidates ();
            var cand_list = builder.get_object ("investigate_candidates_list") as Gtk.ListBox;
            if (cand_list != null) {
                Widgets.clear_listbox (cand_list);
                for (int idx = 0; idx < candidates.size; idx++) {
                    var cand = candidates.get (idx);
                    var row = new Gtk.ListBoxRow ();
                    if (idx % 2 == 1) {
                        row.add_css_class ("sg-row-alt");
                    }
                    var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 3);
                    var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                    int pct = cand.similarity_pct;
                    string sim_css = (pct >= 90)
                        ? "sg-badge-pass"
                        : ((pct >= 60) ? "sg-badge-ahead" : "sg-pill-remote");
                    top.append (Widgets.make_pill (cand.similarity, sim_css));
                    top.append (Widgets.make_pill (cand.sha, (idx == 0) ? "sg-pill-local" : "sg-pill-remote"));
                    top.append (Widgets.make_label (cand.file_path, null, 0.0f, true, Pango.EllipsizeMode.END));
                    top.append (Widgets.make_label (cand.date, "sg-muted"));
                    col.append (top);

                    string sub = "%s · %s · %s".printf (cand.author, cand.line_range, cand.commit_subject);
                    col.append (Widgets.make_label (
                        sub,
                        (idx == 0) ? "sg-secondary" : "sg-muted",
                        0.0f,
                        false,
                        Pango.EllipsizeMode.END
                    ));
                    row.set_child (col);
                    cand_list.append (row);
                }
                Widgets.select_row (cand_list, 0);
            }

            if (candidates.size > 0) {
                var first = candidates.get (0);
                string old_lines = prefix_lines ("-    ", first.snippet_old);
                string new_lines = prefix_lines ("+    ", first.snippet_new);
                string diff_text =
                    "--- a/%s  (%s, %s)\n".printf (first.file_path, first.sha, first.line_range) +
                    "+++ b/console/web/templates/propulsion.html (52a7d91c, lines 10–16)\n" +
                    "@@ -18,5 +10,7 @@\n" +
                    "  <div class=\"telemetry-grid\">\n" +
                    old_lines + "\n" +
                    new_lines + "\n" +
                    "+    <div class=\"metric shortcut-hint\">Arm Preset: Ctrl+Shift+P</div>\n" +
                    "+    <div class=\"metric guard-status\">Abort Guard: Armed (RCS Ready)</div>\n" +
                    "+    <div class=\"metric thermal-margin\">Thermal Margin: +180 K</div>\n" +
                    "  </div>";
                Widgets.populate_unified_diff_view (
                    builder.get_object ("investigate_diff_view") as Gtk.TextView,
                    diff_text
                );
            }
        }

        private static void configure_agent_window (Gtk.Builder builder) {
            var odyssey_sessions = new Gee.ArrayList<AgentSession> ();
            var features_sessions = new Gee.ArrayList<AgentSession> ();
            foreach (var s in SampleData.agent_sessions ()) {
                if (s.repo == "odyssey") {
                    odyssey_sessions.add (s);
                } else if (s.repo == "features-odyssey") {
                    features_sessions.add (s);
                }
            }

            Widgets.populate_agent_sessions_list (
                builder.get_object ("agent_odyssey_sessions_list") as Gtk.ListBox,
                odyssey_sessions
            );
            if (odyssey_sessions.size > 0) {
                Widgets.populate_agent_log_box (
                    builder.get_object ("agent_odyssey_log_box") as Gtk.Box,
                    odyssey_sessions.get (0)
                );
            }

            Widgets.populate_agent_sessions_list (
                builder.get_object ("agent_sessions_list") as Gtk.ListBox,
                features_sessions
            );
            if (features_sessions.size > 0) {
                Widgets.populate_agent_log_box (
                    builder.get_object ("agent_log_box") as Gtk.Box,
                    features_sessions.get (0)
                );
            }
        }

        private static void configure_scoped_log_window (Gtk.Builder builder) {
            var branch_tree = SampleData.branch_tree ();
            var branch_rows = new Gee.ArrayList<BranchEntry> ();
            foreach (var b in branch_tree.get ("Local Branches")) {
                branch_rows.add (b);
            }
            var tags = branch_tree.get ("Tags");
            for (int idx = 0; idx < int.min (3, tags.size); idx++) {
                var tag = tags.get (idx);
                branch_rows.add (new BranchEntry (
                    tag.name,
                    tag.sha,
                    idx + 4,
                    tag.same_state ? "#B9A64C" : "#67B7B1",
                    false,
                    true
                ));
            }

            Widgets.populate_branch_rows_with_swatches (
                builder.get_object ("scoped_log_branches_list") as Gtk.ListBox,
                branch_rows,
                true
            );

            var scoped_commits = SampleData.scoped_log_commits ();
            Widgets.bind_drawing_area (builder, "scoped_log_graph_canvas", (a, cr, w, h) => {
                Renderers.draw_commit_graph (a, cr, w, h, scoped_commits);
            });

            var same_tags = new Gee.ArrayList<string> ();
            foreach (var t in tags) {
                if (t.same_state) {
                    same_tags.add (t.name);
                }
            }
            Widgets.populate_commit_header (
                builder.get_object ("scoped_log_commit_header") as Gtk.Box,
                SampleData.graph_commits ().get (0),
                false,
                same_tags
            );

            populate_commit_files_list (
                builder.get_object ("scoped_log_files_list") as Gtk.ListBox,
                SampleData.scoped_log_files (),
                68,
                20
            );

            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var ribbons = SampleData.propulsion_ribbons ();
            Widgets.populate_diff_side (
                builder.get_object ("scoped_log_diff_left") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("scoped_log_diff_right") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            Widgets.bind_drawing_area (builder, "scoped_log_diff_ribbon", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });
        }

        private static void wire_close_button (Gtk.Builder builder, string button_id, Gtk.Window window) {
            var btn = builder.get_object (button_id) as Gtk.Button;
            if (btn != null) {
                var win_ref = new WeakWindowRef (window);
                btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        w.close ();
                    }
                });
            }
        }

        private static void configure_prefs_window (Gtk.Builder builder, Gtk.Window window) {
            Widgets.select_row (builder.get_object ("prefs_category_list") as Gtk.ListBox, 5);
            wire_close_button (builder, "prefs_cancel_btn", window);
            wire_close_button (builder, "prefs_ok_btn", window);
        }

        private static void configure_repo_selection (Gtk.Builder builder) {
            var repos = SampleData.repositories ();
            var groups_list = builder.get_object ("repo_selection_groups_list") as Gtk.ListBox;
            if (groups_list != null) {
                Widgets.clear_listbox (groups_list);
                int fav_count = 0;
                int orbital_count = 0;
                int ground_count = 0;
                int sandbox_count = 0;
                foreach (var r in repos) {
                    if (r.favorite) {
                        fav_count++;
                    }
                    if (r.group == "Orbital Systems") {
                        orbital_count++;
                    } else if (r.group == "Ground Systems") {
                        ground_count++;
                    } else if (r.group == "Sandbox") {
                        sandbox_count++;
                    }
                }
                string[,] groups = {
                    { "All Repositories", repos.size.to_string (), "sg-repo-symbolic" },
                    { "Favorites", fav_count.to_string (), "" },
                    { "Orbital Systems", orbital_count.to_string (), "sg-folder-symbolic" },
                    { "Ground Systems", ground_count.to_string (), "sg-folder-symbolic" },
                    { "Sandbox", sandbox_count.to_string (), "sg-folder-symbolic" }
                };
                for (int i = 0; i < groups.length[0]; i++) {
                    var row = new Gtk.ListBoxRow ();
                    var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                    if (groups[i, 2] != "") {
                        var img = new Gtk.Image.from_icon_name (groups[i, 2]);
                        img.set_pixel_size (14);
                        box.append (img);
                    } else {
                        box.append (Widgets.make_label ("*", "sg-secondary"));
                    }
                    box.append (Widgets.make_label (groups[i, 0], null, 0.0f, true, Pango.EllipsizeMode.END));
                    box.append (Widgets.make_label (groups[i, 1], "sg-muted"));
                    row.set_child (box);
                    groups_list.append (row);
                }
                Widgets.select_row (groups_list, 0);
            }

            var repos_list = builder.get_object ("repo_selection_list") as Gtk.ListBox;
            if (repos_list != null) {
                Widgets.clear_listbox (repos_list);
                for (int idx = 0; idx < repos.size; idx++) {
                    var repo = repos.get (idx);
                    var row = new Gtk.ListBoxRow ();
                    if (idx % 2 == 1) {
                        row.add_css_class ("sg-row-alt");
                    }
                    var hbox = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
                    var star_lbl = Widgets.make_label (repo.favorite ? "*" : " ", null, 0.5f, false, null, false, 14);
                    star_lbl.set_valign (Gtk.Align.CENTER);
                    hbox.append (star_lbl);

                    var img = new Gtk.Image.from_icon_name ("sg-repo-symbolic");
                    img.set_pixel_size (16);
                    img.set_valign (Gtk.Align.CENTER);
                    hbox.append (img);

                    var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
                    col.set_hexpand (true);

                    var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                    top.append (Widgets.make_label (repo.name, null, 0.0f, false, Pango.EllipsizeMode.END));
                    top.append (Widgets.make_pill (repo.group, "sg-pill-remote"));
                    top.append (Widgets.make_pill (repo.branch, repo.active ? "sg-pill-head" : "sg-pill-local"));
                    if (repo.ahead > 0 || repo.behind > 0) {
                        string txt;
                        if (repo.ahead > 0 && repo.behind == 0) {
                            txt = "+%d".printf (repo.ahead);
                        } else if (repo.behind > 0 && repo.ahead == 0) {
                            txt = "-%d".printf (repo.behind);
                        } else {
                            txt = "+%d-%d".printf (repo.ahead, repo.behind);
                        }
                        top.append (Widgets.make_pill (txt, "sg-badge-ahead"));
                    }
                    col.append (top);
                    col.append (Widgets.make_label (
                        "%s · %s".printf (repo.path, repo.status),
                        "sg-muted",
                        0.0f,
                        false,
                        Pango.EllipsizeMode.END
                    ));
                    hbox.append (col);
                    row.set_child (hbox);
                    repos_list.append (row);
                }
                Widgets.select_row (repos_list, 0);
            }
        }

        private static void configure_dialog_workflow (
            Gtk.Builder builder,
            string screen_id,
            Gtk.Window window
        ) {
            if (screen_id == "clone_wizard") {
                var repos = SampleData.repositories ();
                var clone_list = builder.get_object ("clone_repos_list") as Gtk.ListBox;
                if (clone_list != null) {
                    Widgets.clear_listbox (clone_list);
                    for (int idx = 0; idx < int.min (4, repos.size); idx++) {
                        var repo = repos.get (idx);
                        var row = new Gtk.ListBoxRow ();
                        if (idx % 2 == 1) {
                            row.add_css_class ("sg-row-alt");
                        }
                        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                        var img = new Gtk.Image.from_icon_name ("sg-repo-symbolic");
                        img.set_pixel_size (15);
                        box.append (img);
                        box.append (Widgets.make_label (
                            "nogit-examples/%s".printf (repo.name),
                            null,
                            0.0f,
                            true,
                            Pango.EllipsizeMode.END
                        ));
                        box.append (Widgets.make_pill (repo.group, "sg-pill-remote"));
                        box.append (Widgets.make_pill (repo.branch, "sg-pill-local"));
                        row.set_child (box);
                        clone_list.append (row);
                    }
                    Widgets.select_row (clone_list, 0);
                }
                wire_close_button (builder, "clone_cancel_btn", window);
            } else if (screen_id == "repo_settings") {
                Widgets.select_row (builder.get_object ("repo_settings_tabs_list") as Gtk.ListBox, 2);
                wire_close_button (builder, "repo_settings_cancel_btn", window);
                wire_close_button (builder, "repo_settings_ok_btn", window);
            } else if (screen_id == "stage_view") {
                var files_list = builder.get_object ("stage_view_files_list") as Gtk.ListBox;
                if (files_list != null) {
                    Widgets.clear_listbox (files_list);
                    var unstaged = new Gee.ArrayList<FileEntry> ();
                    foreach (var f in SampleData.local_files ()) {
                        if (!f.staged) {
                            unstaged.add (f);
                        }
                    }
                    for (int idx = 0; idx < unstaged.size; idx++) {
                        var finfo = unstaged.get (idx);
                        bool chk = (finfo.state != "Untracked" && finfo.state != "Conflict");
                        files_list.append (Widgets.make_file_row (
                            finfo,
                            90,
                            -1,
                            190,
                            true,
                            true,
                            chk,
                            (idx % 2 == 1)
                        ));
                    }
                    Widgets.select_row (files_list, 0);
                }

                string inline_diff =
                    "@@ -4,7 +4,9 @@\n" +
                    "-    <span class=\"badge\">Manual Mode</span>\n" +
                    "+    <span class=\"badge shortcut\" data-shortcut=\"Ctrl+Shift+P\">Preset Mode</span>\n" +
                    "-    <label for=\"throttle\">Main Throttle (%)</label>\n" +
                    "+    <label for=\"throttle\">Main Throttle (%) <kbd>Ctrl+Shift+P</kbd></label>\n" +
                    "+    <div class=\"metric shortcut-hint\">Arm Preset: Ctrl+Shift+P</div>";
                Widgets.populate_unified_diff_view (
                    builder.get_object ("stage_view_diff_preview") as Gtk.TextView,
                    inline_diff
                );
                wire_close_button (builder, "stage_view_cancel_btn", window);
            } else if (screen_id == "interactive_rebase") {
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
                wire_close_button (builder, "rebase_cancel_btn", window);
            } else if (screen_id == "merge_rebase_cherrypick") {
                wire_close_button (builder, "mrc_cancel_btn", window);
                var cs_btn = builder.get_object ("mrc_conflict_solver_btn") as Gtk.Button;
                if (cs_btn != null) {
                    var win_ref = new WeakWindowRef (window);
                    cs_btn.clicked.connect (() => {
                        try {
                            var w = win_ref.get_window ();
                            var cs_win = build_screen (
                                "conflict_solver",
                                (w != null) ? w.get_application () : null
                            );
                            cs_win.present ();
                        } catch (GLib.Error e) {
                            warning ("Failed to open conflict_solver: %s", e.message);
                        }
                    });
                }
            } else if (screen_id == "credential_helper") {
                wire_close_button (builder, "cred_cancel_btn", window);
            } else if (screen_id == "commit_dialog") {
                configure_commit_dialog (builder, window);
            } else if (screen_id == "add_branch_dialog") {
                configure_add_branch_dialog (builder, window);
            }
        }

        private static void configure_commit_dialog (Gtk.Builder builder, Gtk.Window window) {
            var radio_local = builder.get_object ("commit_radio_local") as Gtk.CheckButton;
            var radio_staged = builder.get_object ("commit_radio_staged") as Gtk.CheckButton;
            var count_lbl = builder.get_object ("commit_count_label") as Gtk.Label;
            var files_list = builder.get_object ("commit_files_list") as Gtk.ListBox;
            var msg_view = builder.get_object ("commit_message_view") as Gtk.TextView;
            var ok_btn = builder.get_object ("commit_ok_btn") as Gtk.Button;
            var push_btn = builder.get_object ("commit_push_btn") as Gtk.Button;
            var more_chk = builder.get_object ("commit_more_options_check") as Gtk.CheckButton;
            var more_rev = builder.get_object ("commit_more_options_revealer") as Gtk.Revealer;

            if (files_list != null && count_lbl != null && msg_view != null &&
                ok_btn != null && push_btn != null) {
                var ctrl = new CommitDialogController (files_list, count_lbl, msg_view, ok_btn, push_btn);
                window.set_data<CommitDialogController?> ("sg-commit-ctrl", ctrl);
                var ctrl_ref = new WeakObjectRef (ctrl);

                var group = new GLib.SimpleActionGroup ();
                var act_all = new GLib.SimpleAction ("select_all", null);
                act_all.activate.connect (() => {
                    var c = ctrl_ref.get_obj () as CommitDialogController;
                    if (c != null) {
                        c.set_all_checked (true);
                    }
                });
                var act_none = new GLib.SimpleAction ("deselect_all", null);
                act_none.activate.connect (() => {
                    var c = ctrl_ref.get_obj () as CommitDialogController;
                    if (c != null) {
                        c.set_all_checked (false);
                    }
                });
                var act_inv = new GLib.SimpleAction ("invert_selection", null);
                act_inv.activate.connect (() => {
                    var c = ctrl_ref.get_obj () as CommitDialogController;
                    if (c != null) {
                        c.invert_selection ();
                    }
                });
                group.add_action (act_all);
                group.add_action (act_none);
                group.add_action (act_inv);
                window.insert_action_group ("dialog", group);

                if (radio_local != null) {
                    var local_ref = new WeakObjectRef (radio_local);
                    radio_local.toggled.connect (() => {
                        var r = local_ref.get_obj () as Gtk.CheckButton;
                        var c = ctrl_ref.get_obj () as CommitDialogController;
                        if (r != null && c != null && r.get_active ()) {
                            c.populate (SampleData.commit_local_files ());
                        }
                    });
                }
                if (radio_staged != null) {
                    var staged_ref = new WeakObjectRef (radio_staged);
                    radio_staged.toggled.connect (() => {
                        var r = staged_ref.get_obj () as Gtk.CheckButton;
                        var c = ctrl_ref.get_obj () as CommitDialogController;
                        if (r != null && c != null && r.get_active ()) {
                            c.populate (SampleData.commit_staged_files ());
                        }
                    });
                }
                msg_view.get_buffer ().changed.connect (() => {
                    var c = ctrl_ref.get_obj () as CommitDialogController;
                    if (c != null) {
                        c.update_state ();
                    }
                });

                if (radio_staged != null && radio_staged.get_active ()) {
                    ctrl.populate (SampleData.commit_staged_files ());
                } else {
                    ctrl.populate (SampleData.commit_local_files ());
                }
            }

            if (more_chk != null && more_rev != null) {
                var more_chk_ref = new WeakObjectRef (more_chk);
                var more_rev_ref = new WeakObjectRef (more_rev);
                more_chk.toggled.connect (() => {
                    var c = more_chk_ref.get_obj () as Gtk.CheckButton;
                    var r = more_rev_ref.get_obj () as Gtk.Revealer;
                    if (c != null && r != null) {
                        r.set_reveal_child (c.get_active ());
                    }
                });
            }

            wire_close_button (builder, "commit_cancel_btn", window);
            wire_close_button (builder, "commit_ok_btn", window);
            wire_close_button (builder, "commit_push_btn", window);
        }

        private static void configure_add_branch_dialog (Gtk.Builder builder, Gtk.Window window) {
            var entry = builder.get_object ("add_branch_entry") as Gtk.Entry;
            var create_btn = builder.get_object ("add_branch_create_btn") as Gtk.Button;
            var checkout_btn = builder.get_object ("add_branch_checkout_btn") as Gtk.Button;
            var suggest_menu = builder.get_object ("add_branch_suggest_menu") as GLib.Menu;

            if (suggest_menu != null) {
                suggest_menu.remove_all ();
                foreach (string suggestion in SampleData.branch_suggestions ()) {
                    var item = new GLib.MenuItem (suggestion, null);
                    item.set_action_and_target_value ("dialog.suggest_branch", new GLib.Variant.string (suggestion));
                    suggest_menu.append_item (item);
                }
            }

            if (entry != null) {
                var win_ref = new WeakWindowRef (window);
                var entry_ref = new WeakObjectRef (entry);
                var create_ref = (create_btn != null) ? new WeakObjectRef (create_btn) : null;
                var checkout_ref = (checkout_btn != null) ? new WeakObjectRef (checkout_btn) : null;

                entry.changed.connect (() => {
                    var e = entry_ref.get_obj () as Gtk.Entry;
                    if (e == null) {
                        return;
                    }
                    bool valid = e.get_text ().strip ().length > 0;
                    var cb = (create_ref != null) ? (create_ref.get_obj () as Gtk.Button) : null;
                    if (cb != null) {
                        cb.set_sensitive (valid);
                    }
                    var chb = (checkout_ref != null) ? (checkout_ref.get_obj () as Gtk.Button) : null;
                    if (chb != null) {
                        chb.set_sensitive (valid);
                    }
                });
                entry.activate.connect (() => {
                    var e = entry_ref.get_obj () as Gtk.Entry;
                    if (e != null && e.get_text ().strip ().length > 0) {
                        var w = win_ref.get_window ();
                        if (w != null) {
                            w.close ();
                        }
                    }
                });

                bool init_valid = entry.get_text ().strip ().length > 0;
                if (create_btn != null) {
                    create_btn.set_sensitive (init_valid);
                }
                if (checkout_btn != null) {
                    checkout_btn.set_sensitive (init_valid);
                }

                var group = new GLib.SimpleActionGroup ();
                var suggest_act = new GLib.SimpleAction ("suggest_branch", GLib.VariantType.STRING);
                suggest_act.activate.connect ((param) => {
                    var e = entry_ref.get_obj () as Gtk.Entry;
                    if (e != null && param != null) {
                        e.set_text (param.get_string ());
                        e.set_position (-1);
                        e.grab_focus ();
                    }
                });
                group.add_action (suggest_act);
                window.insert_action_group ("dialog", group);
            }

            wire_close_button (builder, "add_branch_cancel_btn", window);
            wire_close_button (builder, "add_branch_create_btn", window);
            wire_close_button (builder, "add_branch_checkout_btn", window);
        }

        private static Gtk.Window? open_modal_dialog (string screen_id, Gtk.Window? parent) {
            try {
                Gtk.Application? app = (parent != null) ? parent.get_application () : null;
                var dlg = build_screen (screen_id, app);
                dlg.set_modal (true);
                if (parent != null) {
                    dlg.set_transient_for (parent);
                }
                dlg.present ();
                if (parent != null) {
                    var hook_box = get_open_window_hook (parent);
                    if (hook_box != null) {
                        hook_box.hook (dlg);
                    }
                }
                return dlg;
            } catch (GLib.Error e) {
                warning ("Failed to open %s: %s", screen_id, e.message);
                return null;
            }
        }

        public static Gtk.Window? open_commit_dialog (Gtk.Window? parent = null) {
            return open_modal_dialog ("commit_dialog", parent);
        }

        public static Gtk.Window? open_add_branch_dialog (Gtk.Window? parent = null) {
            return open_modal_dialog ("add_branch_dialog", parent);
        }

        private static Gtk.Window? resolve_app_parent (Gtk.Application app, string preferred_prefix) {
            var active = app.get_active_window ();
            if (active != null) {
                string? active_sid = get_screen_id (active);
                if (active_sid != null && active_sid.has_prefix (preferred_prefix)) {
                    return active;
                }
            }
            unowned GLib.List<Gtk.Window> wins = app.get_windows ();
            foreach (unowned Gtk.Window w in wins) {
                string? sid = get_screen_id (w);
                if (sid != null && sid.has_prefix (preferred_prefix)) {
                    return w;
                }
            }
            if (active != null) {
                return active;
            }
            return (wins != null) ? wins.data : null;
        }

        public static void register_app_actions (Gtk.Application app) {
            var app_ref = new WeakAppRef (app);
            if (app.lookup_action ("commit") == null) {
                var act_commit = new GLib.SimpleAction ("commit", null);
                act_commit.activate.connect (() => {
                    var a = app_ref.get_app ();
                    if (a == null) {
                        return;
                    }
                    var parent = resolve_app_parent (a, "working_tree_window");
                    if (parent != null) {
                        open_commit_dialog (parent);
                    }
                });
                app.add_action (act_commit);
            }
            if (app.lookup_action ("add_branch") == null) {
                var act_add_branch = new GLib.SimpleAction ("add_branch", null);
                act_add_branch.activate.connect (() => {
                    var a = app_ref.get_app ();
                    if (a == null) {
                        return;
                    }
                    var parent = resolve_app_parent (a, "standard_");
                    if (parent != null) {
                        open_add_branch_dialog (parent);
                    }
                });
                app.add_action (act_add_branch);
            }
        }

        private static void configure_launcher_window (Gtk.Builder builder, Gtk.Window window) {
            var status_lbl = builder.get_object ("launcher_status_label") as Gtk.Label;
            var status_ref = (status_lbl != null) ? new WeakObjectRef (status_lbl) : null;
            var win_ref = new WeakWindowRef (window);
            foreach (string target_sid in SCREEN_ORDER) {
                var spec = SCREEN_REGISTRY.get (target_sid);
                var btn = builder.get_object ("btn_open_%s".printf (target_sid)) as Gtk.Button;
                if (btn == null || spec == null) {
                    continue;
                }
                btn.clicked.connect (() => {
                    try {
                        var w = win_ref.get_window ();
                        var child_win = build_screen (
                            target_sid,
                            (w != null) ? w.get_application () : null
                        );
                        var hook_box = (w != null) ? get_open_window_hook (w) : null;
                        if (hook_box != null) {
                            hook_box.hook (child_win);
                        } else {
                            child_win.present ();
                        }
                        var lbl = (status_ref != null) ? (status_ref.get_obj () as Gtk.Label) : null;
                        if (lbl != null) {
                            lbl.set_text ("Opened %s".printf (spec.title));
                        }
                    } catch (GLib.Error e) {
                        warning ("Failed to open %s: %s", target_sid, e.message);
                    }
                });
            }
        }

        private static void clear_window_loader_data (Gtk.Window window) {
            window.insert_action_group ("dialog", null);
            var commit_ctrl = window.get_data<CommitDialogController?> ("sg-commit-ctrl");
            if (commit_ctrl != null) {
                commit_ctrl.cleanup ();
                window.set_data<CommitDialogController?> ("sg-commit-ctrl", null);
            }
            window.set_data<Gtk.Builder?> ("sg-builder", null);
            window.set_data<OpenWindowHookBox?> ("sg-open-window-hook", null);
            window.set_data<DockWorkspace?> ("sg-dock-workspace", null);
            window.set_data<Gee.Map<string, DockWorkspace>?> ("sg-mode-workspaces", null);
        }

        public static Gtk.Window build_screen (
            string screen_id,
            Gtk.Application? app = null
        ) throws GLib.Error {
            ScreenSpec? spec = null;
            if (screen_id == "launcher") {
                spec = LAUNCHER_SPEC;
            } else if (SCREEN_REGISTRY.has_key (screen_id)) {
                spec = SCREEN_REGISTRY.get (screen_id);
            } else {
                throw new GLib.IOError.NOT_FOUND ("Unknown NoGit screen_id: '%s'", screen_id);
            }

            Theme.ensure_resources ();
            Theme.apply_dark_theme ();
            Theme.register_icon_theme ();

            string resource_path = "/dev/nogit/NoGit/ui/" + spec.ui_file;
            var builder = new Gtk.Builder ();
            builder.add_from_resource (resource_path);

            var window = builder.get_object (spec.root_id) as Gtk.Window;
            if (window == null) {
                throw new GLib.IOError.FAILED (
                    "Object '%s' in %s is not a Gtk.Window",
                    spec.root_id,
                    spec.ui_file
                );
            }

            // Destroy sibling top-level windows in multi-window UI files (e.g. dialogs_workflow.ui)
            var siblings = new Gee.ArrayList<Gtk.Window> ();
            foreach (unowned GLib.Object obj in builder.get_objects ()) {
                var win_obj = obj as Gtk.Window;
                if (win_obj != null && win_obj != window) {
                    siblings.add (win_obj);
                }
            }
            foreach (var sib in siblings) {
                sib.destroy ();
            }

            if (app != null) {
                window.set_application (app);
            }
            window.set_title (spec.title);
            window.set_data<Gtk.Builder> ("sg-builder", builder);
            window.set_data<string> ("sg-screen-id", screen_id);

            switch (screen_id) {
                case "standard_history":
                case "standard_local_files":
                case "standard_agents":
                    configure_standard_window (builder, window, spec.mode_page);
                    break;
                case "log_window":
                    configure_log_window (builder, window);
                    break;
                case "working_tree_window":
                    configure_working_tree_window (builder, window);
                    break;
                case "conflict_solver":
                    configure_conflict_solver (builder);
                    break;
                case "compare_editor":
                    configure_compare_editor (builder);
                    break;
                case "index_editor":
                    configure_index_editor (builder);
                    break;
                case "blame_window":
                    configure_blame_window (builder);
                    break;
                case "investigate":
                    configure_investigate_window (builder);
                    break;
                case "agent_window":
                    configure_agent_window (builder);
                    break;
                case "scoped_git_log":
                    configure_scoped_log_window (builder);
                    break;
                case "prefs_window":
                    configure_prefs_window (builder, window);
                    break;
                case "repo_selection_view":
                    configure_repo_selection (builder);
                    break;
                case "welcome_wizard":
                    wire_close_button (builder, "welcome_finish_btn", window);
                    break;
                case "clone_wizard":
                case "repo_settings":
                case "stage_view":
                case "interactive_rebase":
                case "merge_rebase_cherrypick":
                case "credential_helper":
                case "commit_dialog":
                case "add_branch_dialog":
                    configure_dialog_workflow (builder, screen_id, window);
                    break;
                case "launcher":
                    configure_launcher_window (builder, window);
                    break;
                default:
                    break;
            }

            // Connect cleanup after screen configuration so DockWorkspace close_request
            // flush handlers run before window qdata references are released.
            var cleanup_win_ref = new WeakWindowRef (window);
            window.close_request.connect (() => {
                var w = cleanup_win_ref.get_window ();
                if (w != null && !w.get_hide_on_close ()) {
                    clear_window_loader_data (w);
                }
                return false;
            });
            ((Gtk.Widget) window).destroy.connect (() => {
                var w = cleanup_win_ref.get_window ();
                if (w != null) {
                    clear_window_loader_data (w);
                }
            });

            return window;
        }

        private static void print_usage () {
            stdout.printf ("Usage: nogit [--list | --screen ID | --render-all OUT_DIR | --help]\n\n");
            stdout.printf ("NoGit Dark Theme GTK 4 UI Suite\n\n");
            stdout.printf ("Options:\n");
            stdout.printf ("  --list                 List all NoGit screen IDs and the launcher, then exit.\n");
            stdout.printf ("  --screen ID            Open a specific screen ID (default: launcher).\n");
            stdout.printf ("  --render-all OUT_DIR   Render all screens and launcher to PNG files inside OUT_DIR.\n");
            stdout.printf ("  -h, --help             Show this help message and exit.\n");
        }

        private static void print_screen_list () {
            stdout.printf ("%-26s %s\n", "launcher", LAUNCHER_SPEC.title);
            foreach (string sid in SCREEN_ORDER) {
                var spec = SCREEN_REGISTRY.get (sid);
                if (spec != null) {
                    stdout.printf ("%-26s %s\n", sid, spec.title);
                }
            }
        }

        private static int render_all_screens (string out_dir) {
            if (!Gtk.is_initialized ()) {
                Gtk.init ();
            }
            if (DirUtils.create_with_parents (out_dir, 0755) != 0) {
                stderr.printf ("nogit: failed to create output directory '%s'\n", out_dir);
                return 1;
            }

            var all_ids = new Gee.ArrayList<string> ();
            all_ids.add ("launcher");
            foreach (string sid in SCREEN_ORDER) {
                all_ids.add (sid);
            }

            foreach (string sid in all_ids) {
                Gtk.Window? win = null;
                try {
                    win = build_screen (sid);
                    string out_path = Path.build_filename (out_dir, "%s.png".printf (sid));
                    Widgets.render_widget_to_png (win, out_path);
                    FileInfo info = File.new_for_path (out_path).query_info (
                        FileAttribute.STANDARD_SIZE,
                        FileQueryInfoFlags.NONE
                    );
                    stdout.printf ("%s: %s (%s bytes)\n", sid, out_path, info.get_size ().to_string ());
                } catch (GLib.Error e) {
                    stderr.printf ("nogit: failed to render '%s': %s\n", sid, e.message);
                    if (win != null) {
                        win.close ();
                    }
                    return 1;
                }
                win.close ();
            }
            return 0;
        }

        public static int main_cli (string[] args) {
            bool do_list = false;
            string? screen_arg = null;
            string? render_dir = null;

            for (int i = 1; i < args.length; i++) {
                string arg = args[i];
                if (arg == "-h" || arg == "--help") {
                    print_usage ();
                    return 0;
                } else if (arg == "--list") {
                    do_list = true;
                } else if (arg == "--screen") {
                    if (i + 1 >= args.length) {
                        stderr.printf ("nogit: --screen requires an argument\n");
                        return 2;
                    }
                    screen_arg = args[++i];
                } else if (arg.has_prefix ("--screen=")) {
                    screen_arg = arg.substring ("--screen=".length);
                } else if (arg == "--render-all") {
                    if (i + 1 >= args.length) {
                        stderr.printf ("nogit: --render-all requires a directory argument\n");
                        return 2;
                    }
                    render_dir = args[++i];
                } else if (arg.has_prefix ("--render-all=")) {
                    render_dir = arg.substring ("--render-all=".length);
                } else {
                    stderr.printf ("nogit: unrecognized argument '%s'\n", arg);
                    return 2;
                }
            }

            int mode_count = (do_list ? 1 : 0) + ((screen_arg != null) ? 1 : 0) + ((render_dir != null) ? 1 : 0);
            if (mode_count > 1) {
                stderr.printf ("nogit: --list, --screen, and --render-all are mutually exclusive\n");
                return 2;
            }

            if (do_list) {
                print_screen_list ();
                return 0;
            }

            if (render_dir != null) {
                return render_all_screens (render_dir);
            }

            string screen_id = (screen_arg != null) ? screen_arg : "launcher";
            if (screen_id != "launcher" && !SCREEN_REGISTRY.has_key (screen_id)) {
                var valid = new StringBuilder ("launcher");
                foreach (string sid in SCREEN_ORDER) {
                    valid.append (", ");
                    valid.append (sid);
                }
                stderr.printf ("nogit: Unknown screen ID '%s'. Valid IDs: %s\n", screen_id, valid.str);
                return 2;
            }

            var app = new Gtk.Application ("dev.nogit.NoGit", ApplicationFlags.NON_UNIQUE);
            register_app_actions (app);
            int launch_rc = 0;
            app.activate.connect (() => {
                try {
                    var win = build_screen (screen_id, app);
                    win.present ();
                } catch (GLib.Error e) {
                    stderr.printf ("nogit: failed to build screen '%s': %s\n", screen_id, e.message);
                    launch_rc = 1;
                    app.quit ();
                }
            });
            int app_rc = app.run ({});
            return (launch_rc != 0) ? launch_rc : app_rc;
        }
    }
}
