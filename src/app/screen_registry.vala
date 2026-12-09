using NoGit.UI;

namespace NoGit.App {

    /**
     * All screens of the app: id → ScreenSpec (.ui file, root object, default title) and the
     * View class that configures it. SCREEN_ORDER is the order used by --list, --render-all and
     * the gallery (launcher).
     */
    public class ScreenRegistry : GLib.Object {

        public const string LAUNCHER_ID = "launcher";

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
            "add_branch_dialog",
            "input_dialog",
            "push_dialog",
            "pull_dialog",
            "git_flow",
            "add_submodule_dialog"
        };

        private static ScreenSpec? _launcher_spec = null;
        private static Gee.Map<string, ScreenSpec>? _specs = null;

        public static ScreenSpec LAUNCHER_SPEC {
            get {
                if (_launcher_spec == null) {
                    _launcher_spec = new ScreenSpec (
                        "launcher_window.ui",
                        "launcher_window",
                        N_ ("NoGit GTK 4 UI Suite — Launcher"),
                        null
                    );
                }
                return _launcher_spec;
            }
        }

        public static Gee.Map<string, ScreenSpec> SPECS {
            get {
                if (_specs == null) {
                    var reg = new Gee.HashMap<string, ScreenSpec> ();
                    reg.set ("standard_history", new ScreenSpec (
                        "main_standard_window.ui",
                        "standard_window",
                        N_ ("features-odyssey - NoGit (History)"),
                        "page_history"
                    ));
                    reg.set ("standard_local_files", new ScreenSpec (
                        "main_standard_window.ui",
                        "standard_window",
                        N_ ("features-odyssey - NoGit (Local Files)"),
                        "page_local_files"
                    ));
                    reg.set ("standard_agents", new ScreenSpec (
                        "main_standard_window.ui",
                        "standard_window",
                        N_ ("features-odyssey - NoGit (Agents)"),
                        "page_agents"
                    ));
                    reg.set ("log_window", new ScreenSpec (
                        "main_log_window.ui",
                        "log_window",
                        N_ ("features-odyssey - NoGit (Log)")
                    ));
                    reg.set ("working_tree_window", new ScreenSpec (
                        "main_working_tree_window.ui",
                        "working_tree_window",
                        N_ ("working-tree-odyssey - NoGit (Working Tree)")
                    ));
                    reg.set ("conflict_solver", new ScreenSpec (
                        "tool_conflict_solver.ui",
                        "conflict_solver_window",
                        N_ ("[README.md] - Conflict Solver")
                    ));
                    reg.set ("compare_editor", new ScreenSpec (
                        "tool_compare_editor.ui",
                        "compare_editor_window",
                        N_ ("Compare — propulsion.html")
                    ));
                    reg.set ("index_editor", new ScreenSpec (
                        "tool_index_editor.ui",
                        "index_editor_window",
                        N_ ("Index Editor — propulsion.html")
                    ));
                    reg.set ("blame_window", new ScreenSpec (
                        "tool_blame_window.ui",
                        "blame_window",
                        N_ ("Blame — propulsion.html")
                    ));
                    reg.set ("investigate", new ScreenSpec (
                        "tool_investigate.ui",
                        "investigate_window",
                        N_ ("Investigate — propulsion.html (Blame+Origins)")
                    ));
                    reg.set ("agent_window", new ScreenSpec (
                        "tool_agent_window.ui",
                        "agent_window",
                        N_ ("AI Agents — features-odyssey")
                    ));
                    reg.set ("scoped_git_log", new ScreenSpec (
                        "tool_scoped_git_log.ui",
                        "scoped_log_window",
                        N_ ("Log — propulsion.html")
                    ));
                    reg.set ("prefs_window", new ScreenSpec (
                        "prefs_window.ui",
                        "preferences_window",
                        N_ ("Preferences")
                    ));
                    reg.set ("repo_selection_view", new ScreenSpec (
                        "repo_selection_view.ui",
                        "repo_selection_window",
                        N_ ("Select Repository - NoGit")
                    ));
                    reg.set ("welcome_wizard", new ScreenSpec (
                        "welcome_wizard.ui",
                        "welcome_wizard_window",
                        N_ ("NoGit Setup")
                    ));
                    reg.set ("welcome_wizard_revisit", new ScreenSpec (
                        "welcome_wizard.ui",
                        "welcome_wizard_window",
                        N_ ("NoGit Setup")
                    ));
                    reg.set ("clone_wizard", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_clone_wizard",
                        N_ ("Clone Repository")
                    ));
                    reg.set ("repo_settings", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_repo_settings",
                        N_ ("Repository Settings — features-odyssey")
                    ));
                    reg.set ("stage_view", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_stage_view",
                        N_ ("Stage Changes — features-odyssey")
                    ));
                    reg.set ("interactive_rebase", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_interactive_rebase",
                        N_ ("Interactive Rebase — feature/2284-keyboard-command-shortcuts")
                    ));
                    reg.set ("merge_rebase_cherrypick", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_merge_rebase_cherrypick",
                        N_ ("Merge / Rebase / Cherry-Pick")
                    ));
                    reg.set ("credential_helper", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_credential_helper",
                        N_ ("NoGit Credential Helper")
                    ));
                    reg.set ("commit_dialog", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_commit",
                        N_ ("Commit")
                    ));
                    reg.set ("add_branch_dialog", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_add_branch",
                        N_ ("Add Branch")
                    ));
                    reg.set ("input_dialog", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_input",
                        N_ ("Input")
                    ));
                    reg.set ("push_dialog", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_push",
                        N_ ("Push Commits")
                    ));
                    reg.set ("pull_dialog", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_pull",
                        N_ ("Pull Commits")
                    ));
                    reg.set ("git_flow", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_git_flow",
                        N_ ("Git-Flow Setup")
                    ));
                    reg.set ("add_submodule_dialog", new ScreenSpec (
                        "dialogs_workflow.ui",
                        "dialog_add_submodule",
                        N_ ("Add Submodule")
                    ));
                    _specs = reg;
                }
                return _specs;
            }
        }

        /* Screens that show one repository and need a session (the rest are app-level). */
        private const string[] APP_LEVEL_SCREENS = {
            "launcher", "prefs_window", "repo_selection_view", "welcome_wizard",
            "welcome_wizard_revisit", "clone_wizard", "credential_helper"
        };

        /** Tool windows that open for one file (they take a FileTarget). */
        public static bool is_file_tool (string screen_id) {
            return screen_id == "compare_editor" || screen_id == "index_editor"
                || screen_id == "blame_window" || screen_id == "scoped_git_log"
                || screen_id == "investigate";
        }

        public static bool needs_repository (string screen_id) {
            foreach (unowned string s in APP_LEVEL_SCREENS) {
                if (s == screen_id) {
                    return false;
                }
            }
            return has_screen (screen_id);
        }

        public static bool has_screen (string screen_id) {
            return screen_id == LAUNCHER_ID || SPECS.has_key (screen_id);
        }

        public static ScreenSpec? spec_for (string screen_id) {
            if (screen_id == LAUNCHER_ID) {
                return LAUNCHER_SPEC;
            }
            return SPECS.has_key (screen_id) ? SPECS.get (screen_id) : null;
        }

        public static View create_view (string screen_id) {
            switch (screen_id) {
                case LAUNCHER_ID:
                    return new LauncherView ();
                case "standard_history":
                case "standard_local_files":
                case "standard_agents":
                    return new StandardWindowView ();
                case "log_window":
                    return new LogWindowView ();
                case "working_tree_window":
                    return new WorkingTreeView ();
                case "conflict_solver":
                    return new ConflictSolverView ();
                case "compare_editor":
                    return new CompareEditorView ();
                case "index_editor":
                    return new IndexEditorView ();
                case "blame_window":
                    return new BlameView ();
                case "investigate":
                    return new InvestigateView ();
                case "agent_window":
                    return new AgentWindowView ();
                case "scoped_git_log":
                    return new ScopedLogView ();
                case "prefs_window":
                    return new PrefsView ();
                case "repo_selection_view":
                    return new RepoSelectionView ();
                case "welcome_wizard":
                case "welcome_wizard_revisit":
                    return new WelcomeWizardView ();
                case "commit_dialog":
                    return new CommitDialogView ();
                case "add_branch_dialog":
                    return new AddBranchDialogView ();
                case "input_dialog":
                    return new InputDialogView ();
                case "stage_view":
                    return new StageDialogView ();
                case "repo_settings":
                    return new RepoSettingsView ();
                case "credential_helper":
                    return new CredentialDialogView ();
                case "push_dialog":
                    return new PushDialogView ();
                case "pull_dialog":
                    return new PullDialogView ();
                case "clone_wizard":
                    return new CloneDialogView ();
                case "add_submodule_dialog":
                    return new AddSubmoduleDialogView ();
                default:
                    // interactive_rebase, merge_rebase_cherrypick
                    return new WorkflowDialogView ();
            }
        }
    }
}
