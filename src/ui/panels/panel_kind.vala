namespace NoGit.UI {

    /**
     * Canonical panel types shared across Log, Working Tree, and Standard window layouts.
     */
    public enum PanelKind {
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
        AGENT_COMPOSER,
        WORKTREES
    }

    /**
     * A profile's reference to one panel slot: its kind plus layout-specific binder options.
     */
    public class PanelRef : GLib.Object {
        public PanelKind kind { get; construct; }
        /** Repositories: show the active branch pill in rows. */
        public bool show_repo_branch { get; set; default = false; }
        /** Branches: include graph-visibility checkboxes alongside branch rows. */
        public bool graph_visibility_checkboxes { get; set; default = false; }
        /** Changes: working-tree hunk stage/unstage/discard controls. */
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
            this.show_repo_branch = show_branch;
        }

        public PanelRef.branches (bool with_checkboxes) {
            Object (kind: PanelKind.BRANCHES);
            this.graph_visibility_checkboxes = with_checkboxes;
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
                    return Theme.RESOURCE_PREFIX + "/ui/panels/repositories.ui";
                case PanelKind.BRANCHES:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/branches.ui";
                case PanelKind.GRAPH:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/graph.ui";
                case PanelKind.COMMIT_DETAILS:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/commit_details.ui";
                case PanelKind.COMMIT_FILES:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/commit_files.ui";
                case PanelKind.WORKING_FILES:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/working_files.ui";
                case PanelKind.COMMENTS:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/comments.ui";
                case PanelKind.CHANGES:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/changes.ui";
                case PanelKind.COMMIT_BOX:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/commit_box.ui";
                case PanelKind.JOURNAL:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/journal.ui";
                case PanelKind.HISTORY_SIDEBAR:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/history_sidebar.ui";
                case PanelKind.DIRECTORIES:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/directories.ui";
                case PanelKind.AGENT_SESSIONS:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/agent_sessions.ui";
                case PanelKind.AGENT_CONVERSATION:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/agent_conversation.ui";
                case PanelKind.AGENT_COMPOSER:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/agent_composer.ui";
                case PanelKind.WORKTREES:
                    return Theme.RESOURCE_PREFIX + "/ui/panels/worktrees.ui";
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
                case PanelKind.WORKTREES:
                    return "%s_panel_worktrees".printf (prefix);
                default:
                    return null;
            }
        }

        public static Gtk.Widget load_widget (
            PanelRef pref,
            Gtk.Builder builder,
            string prefix
        ) throws GLib.Error {
            string? resource = template_resource (pref.kind);
            string? root_id = root_object_id (pref.kind, prefix);
            if (resource == null || root_id == null) {
                throw new GLib.IOError.NOT_FOUND ("No template mapping for panel kind %d", (int) pref.kind);
            }
            PanelTemplate.load (builder, resource, prefix);
            var widget = builder.get_object (root_id) as Gtk.Widget;
            if (widget == null) {
                throw new GLib.IOError.FAILED (
                    "Panel template '%s' did not define root widget '%s'", resource, root_id
                );
            }
            return widget;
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
                case PanelKind.WORKTREES:
                    WorktreesPanel.bind (ctx);
                    break;
                default:
                    break;
            }
        }
    }
}
