namespace NoGit.UI {

    /**
     * Metadata for a single registered keyboard shortcut in NoGit.
     */
    public class ShortcutEntry : GLib.Object {
        public string id { get; construct; }
        public string category { get; construct; }
        public string scope { get; construct; }
        public string label { get; construct; }
        public string accel { get; construct; }
        public string? secondary_accel { get; construct; }
        public string action { get; construct; }
        public bool app_global { get; construct; }

        public ShortcutEntry (
            string id,
            string category,
            string scope,
            string label,
            string accel,
            string action,
            bool app_global = false,
            string? secondary_accel = null
        ) {
            Object (
                id: id,
                category: category,
                scope: scope,
                label: label,
                accel: accel,
                action: action,
                app_global: app_global,
                secondary_accel: secondary_accel
            );
        }
    }

    /**
     * Central shortcut catalog, conflict detector, GtkApplication accelerator registrar,
     * menu accelerator annotator, and per-window Gtk.ShortcutController installer.
     */
    public class ShortcutRegistry : GLib.Object {
        private static Gee.ArrayList<ShortcutEntry>? _entries = null;

        private const string[] ALL_SCREENS = {
            "welcome_wizard",
            "prefs_window",
            "standard_history",
            "standard_local_files",
            "standard_agents",
            "log_window",
            "working_tree_window",
            "scoped_git_log",
            "blame_window",
            "compare_editor",
            "index_editor",
            "conflict_solver",
            "investigate",
            "agent_window"
        };

        // Never override built-in GTK TextView / Entry editing bindings.
        private const string[] RESERVED_TEXT_ACCELS = {
            "<Control>c",
            "<Control>x",
            "<Control>v",
            "<Control>a",
            "<Control>z",
            "<Control>y",
            "<Control><Shift>z",
            "<Control>Left",
            "<Control>Right",
            "<Control>Delete"
        };

        public static Gee.List<ShortcutEntry> entries () {
            if (_entries != null) {
                return _entries;
            }
            var list = new Gee.ArrayList<ShortcutEntry> ();

            // General (global)
            list.add (new ShortcutEntry ("app.shortcuts", N_ ("General"), "global", N_ ("Show Keyboard Shortcuts"), "<Control>question", "app.shortcuts", true, "F1"));
            list.add (new ShortcutEntry ("app.repo_open", N_ ("General"), "global", N_ ("Open Repository…"), "<Control>o", "app.repo_open", true));
            list.add (new ShortcutEntry ("app.repo_init", N_ ("General"), "global", N_ ("Initialize Repository…"), "<Control>n", "app.repo_init", true));
            list.add (new ShortcutEntry ("app.repo_clone", N_ ("General"), "global", N_ ("Clone Repository…"), "<Control><Shift>n", "app.repo_clone", true));
            list.add (new ShortcutEntry ("app.preferences", N_ ("General"), "global", N_ ("Open Preferences…"), "<Control>comma", "app.preferences", true));
            list.add (new ShortcutEntry ("app.open_log", N_ ("General"), "global", N_ ("Open Log Window"), "<Control><Shift>l", "app.open_log", true));
            list.add (new ShortcutEntry ("app.new_window", N_ ("General"), "global", N_ ("New Window"), "<Control><Alt>n", "app.new_window", true));
            list.add (new ShortcutEntry ("app.open_wt", N_ ("General"), "global", N_ ("Open Working Tree Window"), "<Control><Shift>t", "app.open_wt", true));
            list.add (new ShortcutEntry ("app.open_standard", N_ ("General"), "global", N_ ("Open Standard Window"), "<Control><Shift>w", "app.open_standard", true));
            list.add (new ShortcutEntry ("app.agent_window", N_ ("General"), "global", N_ ("Open AI Agent Window"), "<Control><Shift>a", "app.agent_window", true));
            list.add (new ShortcutEntry ("window.close", N_ ("General"), "global", N_ ("Close Active Window"), "<Control>w", "window.close", true));
            list.add (new ShortcutEntry ("app.quit", N_ ("General"), "global", N_ ("Quit NoGit"), "<Control>q", "app.quit", true));

            // Repository (main repo windows)
            list.add (new ShortcutEntry ("repo.refresh", N_ ("Repository"), "repo_window", N_ ("Refresh Repository"), "F5", "repo.refresh", true));
            list.add (new ShortcutEntry ("repo.worktree_switcher", N_ ("Repository"), "repo_window", N_ ("Switch Worktree…"), "<Control><Alt>w", "repo.worktree_switcher", true));
            list.add (new ShortcutEntry ("repo.repo_settings", N_ ("Repository"), "repo_window", N_ ("Repository Settings…"), "<Control><Shift>s", "repo.repo_settings", true));
            list.add (new ShortcutEntry ("repo.pull", N_ ("Repository"), "repo_window", N_ ("Pull…"), "<Control><Shift>p", "repo.pull", true));
            list.add (new ShortcutEntry ("repo.push", N_ ("Repository"), "repo_window", N_ ("Push…"), "<Control><Shift>u", "repo.push", true));
            list.add (new ShortcutEntry ("repo.fetch", N_ ("Repository"), "repo_window", N_ ("Fetch"), "<Control><Shift>f", "repo.fetch", true));
            list.add (new ShortcutEntry ("repo.sync", N_ ("Repository"), "repo_window", N_ ("Sync (Pull + Push)"), "<Control>k", "repo.sync", true));
            list.add (new ShortcutEntry ("repo.add_branch", N_ ("Repository"), "repo_window", N_ ("Add Branch…"), "<Control>b", "repo.add_branch", true));
            list.add (new ShortcutEntry ("repo.add_tag", N_ ("Repository"), "repo_window", N_ ("Add Tag…"), "<Control>t", "repo.add_tag", true));
            list.add (new ShortcutEntry ("repo.merge", N_ ("Repository"), "repo_window", N_ ("Merge…"), "<Control><Shift>m", "repo.merge", true));
            list.add (new ShortcutEntry ("repo.rebase", N_ ("Repository"), "repo_window", N_ ("Rebase…"), "<Control><Shift>r", "repo.rebase", true));
            list.add (new ShortcutEntry ("repo.interactive_rebase", N_ ("Repository"), "repo_window", N_ ("Interactive Rebase…"), "<Control><Alt>r", "repo.interactive_rebase", true));
            list.add (new ShortcutEntry ("repo.git_flow", N_ ("Repository"), "repo_window", N_ ("Git-Flow…"), "<Control><Shift>g", "repo.git_flow", true));
            list.add (new ShortcutEntry ("repo.save_stash", N_ ("Repository"), "repo_window", N_ ("Save Stash…"), "<Control><Alt>s", "repo.save_stash", true));
            list.add (new ShortcutEntry ("repo.apply_stash", N_ ("Repository"), "repo_window", N_ ("Apply Stash…"), "<Control><Alt>a", "repo.apply_stash", true));
            list.add (new ShortcutEntry ("repo.investigate", N_ ("Repository"), "global", N_ ("Investigate Origin…"), "<Control>i", "repo.investigate", true));
            // Listed for the help window only: the Repositories panel handles
            // Ctrl+Return on their own list (capture phase), so no window shortcut is installed.
            list.add (new ShortcutEntry ("repo_panel.open_new_window", N_ ("Repository"), "repo_panel", N_ ("Open Repository in New Window"), "<Control>Return", "repopanel.open_row_new_window", false));
            list.add (new ShortcutEntry ("repo.blame", N_ ("Repository"), "repo_window", N_ ("Open Blame…"), "<Control><Shift>b", "repo.blame", true));
            list.add (new ShortcutEntry ("repo.compare", N_ ("Repository"), "repo_window", N_ ("Open Compare Editor…"), "<Control><Shift>d", "repo.compare", true));
            list.add (new ShortcutEntry ("repo.index_editor", N_ ("Repository"), "repo_window", N_ ("Open Index Editor…"), "<Control><Shift>e", "repo.index_editor", true));
            list.add (new ShortcutEntry ("repo.conflict_solver", N_ ("Repository"), "repo_window", N_ ("Open Conflict Solver…"), "<Control><Shift>k", "repo.conflict_solver", true));
            list.add (new ShortcutEntry ("repo.undo_commit", N_ ("Repository"), "repo_window", N_ ("Undo Last Commit"), "<Control><Alt>z", "repo.undo_commit", true));
            list.add (new ShortcutEntry ("repo.abort_operation", N_ ("Repository"), "repo_window", N_ ("Abort In-Progress Operation"), "<Control><Alt>x", "repo.abort_operation", true));

            // Standard window modes
            list.add (new ShortcutEntry ("win.mode_local_files", N_ ("Navigation"), "standard", N_ ("Switch to Local Files Mode"), "<Control>1", "win.mode_local_files"));
            list.add (new ShortcutEntry ("win.mode_history", N_ ("Navigation"), "standard", N_ ("Switch to History Mode"), "<Control>2", "win.mode_history"));
            list.add (new ShortcutEntry ("win.mode_agents", N_ ("Navigation"), "standard", N_ ("Switch to Agents Mode"), "<Control>3", "win.mode_agents"));
            list.add (new ShortcutEntry ("ui.focus_filter", N_ ("Navigation"), "filterable", N_ ("Focus Filter / Search Box"), "<Control>f", "ui.focus_filter"));

            // Working Tree
            list.add (new ShortcutEntry ("repo.stage", N_ ("Working Tree"), "working_tree", N_ ("Stage Selected Files"), "<Control>s", "repo.stage"));
            list.add (new ShortcutEntry ("repo.stage_all", N_ ("Working Tree"), "working_tree", N_ ("Stage All Files"), "<Control><Shift>Return", "repo.stage_all"));
            list.add (new ShortcutEntry ("repo.unstage", N_ ("Working Tree"), "working_tree", N_ ("Unstage Selected Files"), "<Control>u", "repo.unstage"));
            list.add (new ShortcutEntry ("repo.discard", N_ ("Working Tree"), "working_tree", N_ ("Discard Selected Changes…"), "<Control>BackSpace", "repo.discard"));
            list.add (new ShortcutEntry ("repo.commit", N_ ("Working Tree"), "repo_window", N_ ("Commit Staged Changes"), "<Control>Return", "repo.commit"));
            list.add (new ShortcutEntry ("repo.edit_file", N_ ("Working Tree"), "working_tree", N_ ("Edit Selected File"), "<Control>e", "repo.edit_file"));
            list.add (new ShortcutEntry ("repo.show_changes", N_ ("Working Tree"), "working_tree", N_ ("Show Changes of Selected File"), "F4", "repo.compare"));
            list.add (new ShortcutEntry ("repo.rename_file", N_ ("Working Tree"), "working_tree", N_ ("Rename Selected File…"), "F2", "repo.rename_file"));
            list.add (new ShortcutEntry ("view.stage_hunk", N_ ("Working Tree"), "working_tree", N_ ("Stage Selected Hunk"), "<Control>h", "view.stage_hunk"));
            list.add (new ShortcutEntry ("view.unstage_hunk", N_ ("Working Tree"), "working_tree", N_ ("Unstage Selected Hunk"), "<Control><Shift>h", "view.unstage_hunk"));

            // History & Log
            list.add (new ShortcutEntry ("view.show_recyclable", N_ ("History"), "history", N_ ("Toggle Recyclable Commits"), "<Control>r", "view.show_recyclable"));
            list.add (new ShortcutEntry ("view.show_aux", N_ ("History"), "log", N_ ("Toggle Auxiliary Lanes"), "<Control><Shift>x", "view.show_aux"));
            list.add (new ShortcutEntry ("repo.copy_sha", N_ ("History"), "repo_window", N_ ("Copy Selected Commit SHA"), "<Control><Alt>c", "repo.copy_sha"));
            list.add (new ShortcutEntry ("graph.navigate", N_ ("History"), "log", N_ ("Move Commit Selection"), "Down", "graph.down"));

            // Diff & Editors
            list.add (new ShortcutEntry ("view.next_change", N_ ("Diff & Compare"), "diff", N_ ("Jump to Next Change"), "F7", "view.next_change"));
            list.add (new ShortcutEntry ("view.prev_change", N_ ("Diff & Compare"), "diff", N_ ("Jump to Previous Change"), "<Shift>F7", "view.prev_change"));
            list.add (new ShortcutEntry ("view.ignore_ws", N_ ("Diff & Compare"), "diff", N_ ("Toggle Ignore Whitespace"), "<Control><Shift>i", "view.ignore_ws"));
            list.add (new ShortcutEntry ("view.word_wrap", N_ ("Diff & Compare"), "editor", N_ ("Toggle Word Wrap"), "<Alt>z", "view.word_wrap"));
            list.add (new ShortcutEntry ("view.save", N_ ("Diff & Compare"), "editor", N_ ("Save Changes"), "<Control>s", "view.save"));
            list.add (new ShortcutEntry ("view.save_close", N_ ("Diff & Compare"), "editor", N_ ("Save and Close"), "<Control><Alt>Return", "view.save_close"));
            list.add (new ShortcutEntry ("view.reload", N_ ("Diff & Compare"), "editor", N_ ("Reload from Disk"), "<Control>r", "view.reload"));

            // Conflict Solver
            list.add (new ShortcutEntry ("view.next_conflict", N_ ("Conflict Solver"), "conflict_solver", N_ ("Next Conflict"), "F8", "view.next_conflict"));
            list.add (new ShortcutEntry ("view.prev_conflict", N_ ("Conflict Solver"), "conflict_solver", N_ ("Previous Conflict"), "<Shift>F8", "view.prev_conflict"));
            list.add (new ShortcutEntry ("view.take_left", N_ ("Conflict Solver"), "conflict_solver", N_ ("Take Current (Left)"), "<Control><Alt>Left", "view.take_left"));
            list.add (new ShortcutEntry ("view.take_right", N_ ("Conflict Solver"), "conflict_solver", N_ ("Take Incoming (Right)"), "<Control><Alt>Right", "view.take_right"));
            list.add (new ShortcutEntry ("view.take_left_right", N_ ("Conflict Solver"), "conflict_solver", N_ ("Take Left, then Right"), "<Control><Alt>1", "view.take_left_right"));
            list.add (new ShortcutEntry ("view.take_right_left", N_ ("Conflict Solver"), "conflict_solver", N_ ("Take Right, then Left"), "<Control><Alt>2", "view.take_right_left"));
            list.add (new ShortcutEntry ("view.base_changes", N_ ("Conflict Solver"), "conflict_solver", N_ ("Toggle Base Changes"), "<Control><Alt>b", "view.base_changes"));

            // Blame & Investigate
            list.add (new ShortcutEntry ("view.blame_parent", N_ ("Blame & Investigate"), "blame_only", N_ ("Blame Parent Commit"), "<Alt>Up", "view.blame_parent"));
            list.add (new ShortcutEntry ("view.toggle_line_history", N_ ("Blame & Investigate"), "blame_only", N_ ("Toggle Line History"), "<Control>l", "view.toggle_line_history"));
            list.add (new ShortcutEntry ("view.blame_deeper", N_ ("Blame & Investigate"), "investigate", N_ ("Blame Selected Line Deeper"), "<Alt>Down", "view.blame_deeper"));
            list.add (new ShortcutEntry ("view.back", N_ ("Blame & Investigate"), "investigate", N_ ("Step Back in History"), "<Alt>Left", "view.back"));

            // Agents
            list.add (new ShortcutEntry ("repo.new_claude", N_ ("Agents"), "agents", N_ ("New Claude Conversation"), "<Control><Alt>l", "repo.new_claude"));
            list.add (new ShortcutEntry ("repo.new_codex", N_ ("Agents"), "agents", N_ ("New Codex Conversation"), "<Control><Alt>o", "repo.new_codex"));
            list.add (new ShortcutEntry ("view.close_tab", N_ ("Agents"), "agents", N_ ("Close Agent Conversation Tab"), "<Control>F4", "view.close_tab"));

            _entries = list;
            return _entries;
        }

        /** The primary accelerator of `action` (a detailed `repo.*` name), or null. */
        public static string? accel_for_action (string action) {
            foreach (var e in entries ()) {
                if (e.action == action) {
                    return e.accel;
                }
            }
            return null;
        }

        public static bool screen_uses_scope (string screen_id, string scope) {
            bool is_standard = screen_id.has_prefix ("standard");
            switch (scope) {
                case "global":
                    return true;
                case "repo_window":
                    return is_standard || screen_id == "log_window" || screen_id == "working_tree_window";
                case "standard":
                    return is_standard;
                case "working_tree":
                    return is_standard || screen_id == "working_tree_window";
                case "history":
                    return is_standard || screen_id == "log_window" || screen_id == "scoped_git_log";
                case "log":
                    return screen_id == "log_window";
                case "filterable":
                    return is_standard || screen_id == "log_window" || screen_id == "working_tree_window"
                        || screen_id == "scoped_git_log" || screen_id == "blame_window";
                case "diff":
                    return is_standard || screen_id == "log_window" || screen_id == "working_tree_window"
                        || screen_id == "scoped_git_log" || screen_id == "compare_editor"
                        || screen_id == "index_editor" || screen_id == "conflict_solver"
                        || screen_id == "blame_window";
                case "editor":
                    return screen_id == "compare_editor" || screen_id == "index_editor"
                        || screen_id == "conflict_solver";
                case "conflict_solver":
                    return screen_id == "conflict_solver";
                case "blame_only":
                    return screen_id == "blame_window";
                case "investigate":
                    return screen_id == "investigate";
                case "agents":
                    return is_standard || screen_id == "agent_window";
                default:
                    return false;
            }
        }

        private static bool scopes_overlap (string scope_a, string scope_b) {
            foreach (var screen in ALL_SCREENS) {
                if (screen_uses_scope (screen, scope_a) && screen_uses_scope (screen, scope_b)) {
                    return true;
                }
            }
            return false;
        }

        private static string normalize_accel (string accel) {
            uint key;
            Gdk.ModifierType mods;
            if (Gtk.accelerator_parse (accel, out key, out mods)) {
                return Gtk.accelerator_name (key, mods);
            }
            return accel;
        }

        /**
         * Returns a list of human-readable conflict descriptions; empty when consistent.
         */
        public static Gee.List<string> find_conflicts () {
            var conflicts = new Gee.ArrayList<string> ();
            var all = entries ();
            for (int i = 0; i < all.size; i++) {
                var a = all.get (i);
                string[] accels_a = (a.secondary_accel != null)
                    ? new string[] { a.accel, a.secondary_accel }
                    : new string[] { a.accel };
                foreach (var acc in accels_a) {
                    string norm = normalize_accel (acc);
                    foreach (var reserved in RESERVED_TEXT_ACCELS) {
                        if (norm == normalize_accel (reserved)) {
                            conflicts.add ("Reserved GTK text shortcut %s used by %s".printf (acc, a.id));
                        }
                    }
                    for (int j = i + 1; j < all.size; j++) {
                        var b = all.get (j);
                        if (!scopes_overlap (a.scope, b.scope)) {
                            continue;
                        }
                        string[] accels_b = (b.secondary_accel != null)
                            ? new string[] { b.accel, b.secondary_accel }
                            : new string[] { b.accel };
                        foreach (var acc_b in accels_b) {
                            if (norm == normalize_accel (acc_b)) {
                                conflicts.add ("Conflict on %s between %s (%s) and %s (%s)".printf (
                                    acc, a.id, a.scope, b.id, b.scope));
                            }
                        }
                    }
                }
            }
            return conflicts;
        }

        public static string format_accel_label (string accel) {
            uint key;
            Gdk.ModifierType mods;
            if (Gtk.accelerator_parse (accel, out key, out mods)) {
                return Gtk.accelerator_get_label (key, mods);
            }
            return accel;
        }

        /** Registers all `app_global` accelerators on `app`. */
        public static void install_app_accels (Gtk.Application app) {
            foreach (var e in entries ()) {
                if (!e.app_global) {
                    continue;
                }
                if (e.secondary_accel != null) {
                    app.set_accels_for_action (e.action, { e.accel, e.secondary_accel });
                } else {
                    app.set_accels_for_action (e.action, { e.accel });
                }
            }
        }

        /** Attaches scoped keyboard shortcuts to `win` for `screen_id`. */
        public static void install_window_shortcuts (Gtk.Window win, string screen_id) {
            var ctrl = new Gtk.ShortcutController ();
            ctrl.set_scope (Gtk.ShortcutScope.MANAGED);
            int count = 0;

            foreach (var e in entries ()) {
                if (e.app_global || !screen_uses_scope (screen_id, e.scope) || e.action == "graph.down") {
                    continue;
                }
                if (e.action == "ui.focus_filter") {
                    var win_ref = new WeakWindowRef (win);
                    var trigger = Gtk.ShortcutTrigger.parse_string (e.accel);
                    if (trigger != null) {
                        ctrl.add_shortcut (new Gtk.Shortcut (trigger, new Gtk.CallbackAction ((w, args) => {
                            var rw = win_ref.get_window ();
                            if (rw == null) {
                                return false;
                            }
                            return focus_visible_search_entry (rw);
                        })));
                        count++;
                    }
                    continue;
                }
                var trigger = Gtk.ShortcutTrigger.parse_string (e.accel);
                if (trigger != null) {
                    var act = new Gtk.NamedAction (e.action);
                    ctrl.add_shortcut (new Gtk.Shortcut (trigger, act));
                    count++;
                }
            }
            if (count > 0) {
                // Through Gtk.Widget: on a Gtk.Window, Vala binds a bare add_controller to
                // Gtk.ShortcutManager's, which registers the controller without attaching it to
                // the window, and GTK 4.24 crashes on the widgetless controller at the next key press.
                ((Gtk.Widget) win).add_controller (ctrl);
                WindowAttachments.of (win).track_controller (ctrl);
            }
        }

        /** Annotates menu items in `builder` with matching accelerator hints for `screen_id`. */
        public static void install_menu_accels (Gtk.Builder builder, string screen_id) {
            var by_action = new Gee.HashMap<string, string> ();
            foreach (var e in entries ()) {
                if (screen_uses_scope (screen_id, e.scope) && !by_action.has_key (e.action)) {
                    by_action.set (e.action, e.accel);
                }
            }
            foreach (unowned GLib.Object obj in builder.get_objects ()) {
                var menu = obj as GLib.Menu;
                if (menu != null) {
                    annotate_menu (menu, by_action);
                }
            }
        }

        private static void annotate_menu (GLib.Menu menu, Gee.Map<string, string> accels) {
            int n = menu.get_n_items ();
            for (int i = 0; i < n; i++) {
                var sub = menu.get_item_link (i, GLib.Menu.LINK_SUBMENU) as GLib.Menu;
                if (sub != null) {
                    annotate_menu (sub, accels);
                }
                var sec = menu.get_item_link (i, GLib.Menu.LINK_SECTION) as GLib.Menu;
                if (sec != null) {
                    annotate_menu (sec, accels);
                }
                var act_var = menu.get_item_attribute_value (i, GLib.Menu.ATTRIBUTE_ACTION, GLib.VariantType.STRING);
                if (act_var == null) {
                    continue;
                }
                string act_name = act_var.get_string ();
                if (!accels.has_key (act_name)) {
                    continue;
                }
                var existing = menu.get_item_attribute_value (i, "accel", GLib.VariantType.STRING);
                if (existing != null) {
                    continue;
                }
                var item = new GLib.MenuItem.from_model (menu, i);
                item.set_attribute_value ("accel", new GLib.Variant.string (accels.get (act_name)));
                menu.remove (i);
                menu.insert_item (i, item);
            }
        }

        private static bool focus_visible_search_entry (Gtk.Widget root) {
            var win = root as Gtk.Window;
            if (win != null) {
                var focused = win.get_focus ();
                if (focused != null) {
                    Gtk.Widget? anc = focused;
                    while (anc != null && anc != root) {
                        var b = anc as Gtk.Buildable;
                        string? bid = b != null ? b.get_buildable_id () : null;
                        if (bid != null && (bid.has_suffix ("_panel_repositories") || bid.has_suffix ("_panel_branches"))) {
                            var local = find_visible_search_entry (anc, false);
                            if (local != null) {
                                local.grab_focus ();
                                return true;
                            }
                            break;
                        }
                        anc = anc.get_parent ();
                    }
                }
            }
            var match = find_visible_search_entry (root, true)
                ?? find_visible_search_entry (root, false);
            if (match == null) {
                return false;
            }
            match.grab_focus ();
            return true;
        }

        private static Gtk.SearchEntry? find_visible_search_entry (Gtk.Widget w, bool skip_panel_filters) {
            if (!w.get_visible ()) {
                return null;
            }
            var se = w as Gtk.SearchEntry;
            if (se != null && se.get_mapped () && se.get_sensitive ()) {
                if (skip_panel_filters) {
                    var b = se as Gtk.Buildable;
                    string? bid = b != null ? b.get_buildable_id () : null;
                    if (bid != null && (bid.has_suffix ("_repos_filter") || bid.has_suffix ("_branches_filter"))) {
                        return null;
                    }
                }
                return se;
            }
            Gtk.Widget? child = w.get_first_child ();
            while (child != null) {
                var found = find_visible_search_entry (child, skip_panel_filters);
                if (found != null) {
                    return found;
                }
                child = child.get_next_sibling ();
            }
            return null;
        }
    }

    /**
     * Accessible label/role helpers for icon buttons and custom drawing areas.
     */
    public class AccessibilityHelper : GLib.Object {

        /** Sets the accessible description only (the label is still the widget's own text). */
        public static void set_accessible_description (Gtk.Widget widget, string description) {
            var props = new Gtk.AccessibleProperty[] { Gtk.AccessibleProperty.DESCRIPTION };
            var vals = new GLib.Value[1];
            vals[0] = GLib.Value (typeof (string));
            vals[0].set_string (description);
            widget.update_property_value (props, vals);
        }

        public static void set_accessible_label (Gtk.Widget widget, string label) {
            var props = new Gtk.AccessibleProperty[] { Gtk.AccessibleProperty.LABEL };
            var vals = new GLib.Value[1];
            vals[0] = GLib.Value (typeof (string));
            vals[0].set_string (label);
            widget.update_property_value (props, vals);
        }

        public static void set_accessible_label_and_description (
            Gtk.Widget widget,
            string label,
            string description
        ) {
            var props = new Gtk.AccessibleProperty[] {
                Gtk.AccessibleProperty.LABEL,
                Gtk.AccessibleProperty.DESCRIPTION
            };
            var vals = new GLib.Value[2];
            vals[0] = GLib.Value (typeof (string));
            vals[0].set_string (label);
            vals[1] = GLib.Value (typeof (string));
            vals[1].set_string (description);
            widget.update_property_value (props, vals);
        }

        public static void mark_presentation (Gtk.Widget widget, string? label = null) {
            widget.accessible_role = Gtk.AccessibleRole.PRESENTATION;
            if (label != null && label != "") {
                set_accessible_label (widget, label);
            }
        }

        /**
         * Ensures every button/toggle/menu button with a tooltip gets a matching accessible label
         * when it does not carry a visible text label.
         */
        public static void apply_defaults (Gtk.Widget root) {
            visit_widget (root);
        }

        public static bool button_has_visible_text (Gtk.Widget btn) {
            if (btn is Gtk.Button) {
                string? l = ((Gtk.Button) btn).get_label ();
                if (l != null && l.strip () != "") {
                    return true;
                }
            } else if (btn is Gtk.MenuButton) {
                string? l = ((Gtk.MenuButton) btn).get_label ();
                if (l != null && l.strip () != "") {
                    return true;
                }
            }
            return subtree_has_label (btn);
        }

        private static bool subtree_has_label (Gtk.Widget root) {
            Gtk.Widget? c = root.get_first_child ();
            while (c != null) {
                if (c is Gtk.Label) {
                    string? txt = ((Gtk.Label) c).get_text ();
                    if (txt != null && txt.strip () != "") {
                        return true;
                    }
                }
                if (subtree_has_label (c)) {
                    return true;
                }
                c = c.get_next_sibling ();
            }
            return false;
        }

        private static void visit_widget (Gtk.Widget w) {
            if (w is Gtk.WindowControls || w is Gtk.DropDown || w is Gtk.SearchEntry
                || w is Gtk.SpinButton || w is Gtk.PopoverMenuBar || w is Gtk.Scrollbar) {
                return;
            }
            if (w is Gtk.Button || w is Gtk.MenuButton) {
                if (!button_has_visible_text (w)) {
                    string? tip = w.get_tooltip_text ();
                    if (tip != null && tip.strip () != "") {
                        set_accessible_label (w, tip.strip ());
                    }
                }
                if (w is Gtk.MenuButton) {
                    return;
                }
            }
            Gtk.Widget? c = w.get_first_child ();
            while (c != null) {
                visit_widget (c);
                c = c.get_next_sibling ();
            }
        }
    }
}
