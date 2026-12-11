namespace NoGit.UI {

    /**
     * Canonical panel types shared across Log, Working Tree, and Standard window layouts.
     * Panels still embedded in the legacy window .ui files remain LEGACY until extracted.
     */
    public enum PanelKind {
        LEGACY,
        REPOSITORIES,
        BRANCHES,
        GRAPH,
        COMMIT_DETAILS,
        COMMIT_FILES,
        WORKING_FILES,
        COMMENTS,
        CHANGES,
        COMMIT_BOX,
        JOURNAL,
        HISTORY_SIDEBAR,
        DIRECTORIES,
        AGENT_SESSIONS,
        AGENT_CONVERSATION,
        AGENT_COMPOSER
    }

    /**
     * A profile's reference to one panel slot: its kind plus layout-specific binder options.
     */
    public class PanelRef : GLib.Object {
        public PanelKind kind { get; construct; }
        /** Repositories: show active branch pill; Branches: graph-visibility checkboxes vs groups. */
        public bool branch_visibility { get; set; default = false; }
        /** Changes: working-tree hunk stage/unstage/discard + Compare against HEAD controls. */
        public bool hunk_buttons { get; set; default = false; }
        /** Changes: commit-diff previous/next navigation and stats badge. */
        public bool diff_nav { get; set; default = true; }
        /** Changes: register view.stage_hunk / unstage_hunk / revert_hunk actions on the window. */
        public bool register_view_actions { get; set; default = true; }

        public PanelRef (PanelKind kind) {
            Object (kind: kind);
        }

        public PanelRef.repositories (bool show_branch) {
            Object (kind: PanelKind.REPOSITORIES);
            this.branch_visibility = show_branch;
        }

        public PanelRef.branches (bool with_checkboxes) {
            Object (kind: PanelKind.BRANCHES);
            this.branch_visibility = with_checkboxes;
        }

        public PanelRef.changes (bool hunk_buttons, bool diff_nav, bool register_view_actions = true) {
            Object (kind: PanelKind.CHANGES);
            this.hunk_buttons = hunk_buttons;
            this.diff_nav = diff_nav;
            this.register_view_actions = register_view_actions;
        }
    }

    /**
     * Central registry mapping each PanelKind to its UI fragment resource, root widget id,
     * and view-model binding entry point.
     */
    public class PanelCatalog : GLib.Object {

        public static string? template_resource (PanelKind kind) {
            switch (kind) {
                case PanelKind.REPOSITORIES:
                    return "/dev/nogit/NoGit/ui/panels/repositories.ui";
                case PanelKind.BRANCHES:
                    return "/dev/nogit/NoGit/ui/panels/branches.ui";
                case PanelKind.GRAPH:
                    return "/dev/nogit/NoGit/ui/panels/graph.ui";
                case PanelKind.COMMIT_DETAILS:
                    return "/dev/nogit/NoGit/ui/panels/commit_details.ui";
                case PanelKind.COMMIT_FILES:
                    return "/dev/nogit/NoGit/ui/panels/commit_files.ui";
                case PanelKind.WORKING_FILES:
                    return "/dev/nogit/NoGit/ui/panels/working_files.ui";
                case PanelKind.COMMENTS:
                    return "/dev/nogit/NoGit/ui/panels/comments.ui";
                case PanelKind.CHANGES:
                    return "/dev/nogit/NoGit/ui/panels/changes.ui";
                case PanelKind.COMMIT_BOX:
                    return "/dev/nogit/NoGit/ui/panels/commit_box.ui";
                case PanelKind.JOURNAL:
                    return "/dev/nogit/NoGit/ui/panels/journal.ui";
                case PanelKind.HISTORY_SIDEBAR:
                    return "/dev/nogit/NoGit/ui/panels/history_sidebar.ui";
                case PanelKind.DIRECTORIES:
                    return "/dev/nogit/NoGit/ui/panels/directories.ui";
                case PanelKind.AGENT_SESSIONS:
                    return "/dev/nogit/NoGit/ui/panels/agent_sessions.ui";
                case PanelKind.AGENT_CONVERSATION:
                    return "/dev/nogit/NoGit/ui/panels/agent_conversation.ui";
                case PanelKind.AGENT_COMPOSER:
                    return "/dev/nogit/NoGit/ui/panels/agent_composer.ui";
                default:
                    return null;
            }
        }

        public static string? root_object_id (PanelKind kind, string prefix) {
            switch (kind) {
                case PanelKind.REPOSITORIES:
                    return "%s_panel_repositories".printf (prefix);
                case PanelKind.BRANCHES:
                    return "%s_panel_branches".printf (prefix);
                case PanelKind.GRAPH:
                    return "%s_panel_graph".printf (prefix);
                case PanelKind.COMMIT_DETAILS:
                case PanelKind.COMMIT_BOX:
                    return "%s_panel_commit".printf (prefix);
                case PanelKind.COMMENTS:
                    return "%s_panel_comments".printf (prefix);
                case PanelKind.COMMIT_FILES:
                case PanelKind.WORKING_FILES:
                    return "%s_panel_files".printf (prefix);
                case PanelKind.CHANGES:
                    return "%s_panel_changes".printf (prefix);
                case PanelKind.JOURNAL:
                    return "%s_panel_journal".printf (prefix);
                case PanelKind.HISTORY_SIDEBAR:
                    return "%s_panel_sidebar".printf (prefix);
                case PanelKind.DIRECTORIES:
                    return "%s_panel_directories".printf (prefix);
                case PanelKind.AGENT_SESSIONS:
                    return "%s_panel_sessions".printf (prefix);
                case PanelKind.AGENT_CONVERSATION:
                    return "%s_panel_conversation".printf (prefix);
                case PanelKind.AGENT_COMPOSER:
                    return "%s_panel_composer".printf (prefix);
                default:
                    return null;
            }
        }

        public static Gtk.Widget? load_widget (PanelRef pref, Gtk.Builder builder, string prefix) {
            string? resource = template_resource (pref.kind);
            string? root_id = root_object_id (pref.kind, prefix);
            if (resource == null || root_id == null) {
                return null;
            }
            try {
                PanelTemplate.load (builder, resource, prefix);
            } catch (GLib.Error e) {
                warning ("Failed to load panel template '%s': %s", resource, e.message);
                return null;
            }
            return builder.get_object (root_id) as Gtk.Widget;
        }

        public static void bind (PanelRef pref, PanelContext ctx) {
            switch (pref.kind) {
                case PanelKind.REPOSITORIES:
                    RepositoriesPanel.bind (ctx, pref);
                    break;
                case PanelKind.BRANCHES:
                    BranchesPanel.bind (ctx, pref);
                    break;
                case PanelKind.GRAPH:
                    GraphPanel.bind (ctx);
                    break;
                case PanelKind.COMMIT_DETAILS:
                    CommitDetailsPanel.bind (ctx);
                    break;
                case PanelKind.COMMENTS:
                    CommentsPanel.bind (ctx);
                    break;
                case PanelKind.COMMIT_FILES:
                    CommitFilesPanel.bind (ctx);
                    break;
                case PanelKind.WORKING_FILES:
                    WorkingFilesPanel.bind (ctx);
                    break;
                case PanelKind.CHANGES:
                    ChangesPanel.bind (ctx, pref);
                    break;
                case PanelKind.COMMIT_BOX:
                    CommitBoxPanel.bind (ctx);
                    break;
                case PanelKind.JOURNAL:
                    JournalPanel.bind (ctx);
                    break;
                case PanelKind.HISTORY_SIDEBAR:
                    HistorySidebarPanel.bind (ctx);
                    break;
                case PanelKind.DIRECTORIES:
                    DirectoriesPanel.bind (ctx);
                    break;
                case PanelKind.AGENT_SESSIONS:
                    AgentSessionsPanel.bind (ctx);
                    break;
                case PanelKind.AGENT_CONVERSATION:
                    AgentConversationPanel.bind (ctx);
                    break;
                case PanelKind.AGENT_COMPOSER:
                    AgentComposerPanel.bind (ctx);
                    break;
                default:
                    break;
            }
        }

        public static Gtk.Widget? mount (PanelRef pref, PanelContext ctx) {
            var widget = load_widget (pref, ctx.builder, ctx.prefix);
            if (widget != null) {
                bind (pref, ctx);
            }
            return widget;
        }
    }
}
