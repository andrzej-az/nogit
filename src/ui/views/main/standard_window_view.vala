using NoGit.Fixtures;

namespace NoGit.UI {

    /** Standard window: History, Local Files and Agents modes, each with its own dock workspace. */
    public class StandardWindowView : View {

        protected override void configure () {
            configure_standard_window (builder, window, spec.mode_page);
        }

        internal static void configure_standard_window (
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
            ViewHelpers.populate_commit_files_list (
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

            ViewHelpers.populate_commit_files_list (
                builder.get_object ("standard_local_files_list") as Gtk.ListBox,
                unstaged
            );
            ViewHelpers.populate_commit_files_list (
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
                false
            );
            if (hist_mounted != null) {
                mode_workspaces.set ("page_history", hist_mounted.workspace);
                hist_mounted.panel_widgets.get ("sidebar").add_css_class ("sg-pane-recessed");
                ViewHelpers.strip_simple_header (hist_mounted.panel_widgets.get ("commit"));
                hist_mounted.panel_widgets.get ("commit").add_css_class ("sg-pane");
                hist_mounted.panel_widgets.get ("graph").add_css_class ("sg-pane");
                hist_mounted.panel_widgets.get ("files").add_css_class ("sg-pane");
                hist_mounted.panel_widgets.get ("changes").add_css_class ("sg-pane");
                ViewHelpers.convert_to_subtoolbar (builder, "std_history_graph_toolbar", "std_history_graph_title_label", null, true);
                ViewHelpers.convert_to_subtoolbar (builder, "std_history_files_toolbar", "std_history_files_title_label", null, true);
                ViewHelpers.convert_to_subtoolbar (
                    builder,
                    "std_history_changes_toolbar",
                    "std_history_changes_title_label",
                    "propulsion.html",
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
                    "propulsion.html (EOL: Unix)",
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
            window.close_request.connect (() => {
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

            var repo_actions = View.repo_actions_of (window);
            if (repo_actions != null && repo_actions.lookup_action ("add_branch") == null) {
                var act_add_branch = new GLib.SimpleAction ("add_branch", null);
                act_add_branch.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "add_branch_dialog", true);
                    }
                });
                repo_actions.add_action (act_add_branch);
            }
            var add_branch_btn = builder.get_object ("std_btn_add_branch") as Gtk.Button;
            if (add_branch_btn != null) {
                add_branch_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "add_branch_dialog", true);
                    }
                });
            }
        }
    }
}
