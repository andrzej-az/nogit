using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public class PrefCategoryItem : GLib.Object {
        public string id { get; construct; }
        public string title { get; construct; }
        public string subtitle { get; construct; }
        public string? badge { get; construct; }

        public PrefCategoryItem (string id, string title, string subtitle, string? badge = null) {
            Object (id: id, title: title, subtitle: subtitle, badge: badge);
        }
    }

    public class LowLevelPrefRow : GLib.Object {
        public string key { get; construct; }
        public string current_value { get; set; }
        public string default_value { get; construct; }
        public bool is_modified { get; set; }

        public LowLevelPrefRow (string key, string current_value, string default_value) {
            Object (key: key, current_value: current_value, default_value: default_value,
                    is_modified: current_value != default_value);
        }
    }

    /**
     * Preferences window controller (`prefs_window.ui`): maintains an isolated draft copy of all
     * GSettings and global git config fields, validates inputs, queues global config writes in
     * `"__global__"` order on Apply/OK, and discards cleanly on Cancel.
     */
    public class PrefsViewModel : ViewModel {
        public const string WHAT_IS_SENT_TEXT = N_ (
            "All AI providers are disabled by default. When enabled and triggered manually, " +
            "NoGit sends only the current worktree directory (agent sessions) or staged/selected diff capped at 200 KiB (presets). " +
            "API keys and credentials stay in your OS keyring or provider CLI config; NOGIT_* and askpass variables are scrubbed."
        );

        public AppServices services { get; construct; }
        public GLib.ListStore categories { get; private set; }
        public PrefCategoryItem? selected_category { get; set; default = null; }
        public string search_query { get; set; default = ""; }

        // Draft: User Interface
        public uint theme_index { get; set; default = 0; }
        public uint main_window_index { get; set; default = 0; }
        public uint dblclick_index { get; set; default = 0; }
        public uint filename_match_index { get; set; default = 0; }
        public uint date_format_index { get; set; default = 0; }
        public uint time_format_index { get; set; default = 0; }
        public string live_datetime_preview { get; private set; default = ""; }
        public int suppressed_confirmations_count { get; private set; default = 0; }
        /** Interface font family; "" keeps the built-in font. */
        public string interface_font_family { get; set; default = ""; }
        public int interface_font_size { get; set; default = SettingsService.DEFAULT_FONT_SIZE; }
        /** Code font family; "" keeps the built-in monospace font. */
        public string code_font_family { get; set; default = ""; }
        public int code_font_size { get; set; default = SettingsService.DEFAULT_FONT_SIZE; }
        /** Code line height as a multiple of the font's normal line height (1.0 = normal). */
        public double code_line_spacing { get; set; default = 1.0; }

        // Draft: Built-In Text Editors
        public int tab_width { get; set; default = 4; }
        public bool diff_word_wrap { get; set; default = false; }
        public bool diff_compact { get; set; default = true; }
        public int diff_context_lines { get; set; default = 3; }
        public uint diff_whitespace_index { get; set; default = 0; }
        public int max_diff_mib { get; set; default = 16; }

        private bool initial_diff_compact = true;

        // Draft: Commands
        public uint pull_strategy_index { get; set; default = 0; }
        public int auto_fetch_minutes { get; set; default = 0; }
        public bool confirm_destructive { get; set; default = true; }
        public uint submodule_auto_update_index { get; set; default = 0; }
        public uint log_order_index { get; set; default = 0; }
        public uint untracked_mode_index { get; set; default = 0; }
        /** Worktrees: 0 = next to the repository, 1 = in one folder. */
        public uint worktree_location_index { get; set; default = 0; }
        public string worktree_root { get; set; default = ""; }
        public string worktree_name_pattern { get; set; default = "{repo}-{branch}"; }
        /** Worktrees: 0 = switch this window, 1 = open a new window, 2 = stay. */
        public uint worktree_after_create_index { get; set; default = 0; }
        /** An example folder for the current worktree choices, e.g. "~/code/nogit-feature-login". */
        public string worktree_path_preview { get; private set; default = ""; }

        // Draft: Git Executable
        public string git_path { get; set; default = ""; }
        public string git_version_status { get; private set; default = ""; }
        public bool git_valid { get; private set; default = true; }

        // Draft: Git Config (global)
        public string global_user_name { get; set; default = ""; }
        public string global_user_email { get; set; default = ""; }
        public string global_init_branch { get; set; default = ""; }
        public string global_pull_rebase { get; set; default = ""; }
        public string global_core_autocrlf { get; set; default = ""; }
        public string global_http_proxy { get; set; default = ""; }
        public string global_config_origins { get; private set; default = ""; }

        private string loaded_user_name = "";
        private string loaded_user_email = "";
        private string loaded_init_branch = "";
        private string loaded_pull_rebase = "";
        private string loaded_core_autocrlf = "";
        private string loaded_http_proxy = "";

        // Draft: Authentication
        public GLib.ListStore saved_credentials { get; private set; }
        public string ssh_agent_status { get; private set; default = ""; }

        // Draft: AI Integration
        public bool claude_enabled { get; set; default = false; }
        public bool codex_enabled { get; set; default = false; }
        public string claude_path { get; set; default = ""; }
        public string codex_path { get; set; default = ""; }
        public string claude_version_status { get; set; default = ""; }
        public string codex_version_status { get; set; default = ""; }
        public uint default_provider_index { get; set; default = 0; }
        public string default_claude_model { get; set; default = "sonnet"; }
        public string default_codex_model { get; set; default = "o4-mini"; }
        public uint default_effort_index { get; set; default = 1; }
        public uint default_sandbox_index { get; set; default = 0; }
        public string ai_worktree_root { get; set; default = ""; }

        // Privacy
        public bool auto_fetch_enabled { get; set; default = false; }
        public string confirmed_presets_summary { get; private set; default = ""; }

        // Low-level table
        public GLib.ListStore low_level_rows { get; private set; }

        // Validation & Apply status
        public string? validation_error { get; private set; default = null; }
        public bool can_apply { get; private set; default = true; }
        public bool loading_external { get; private set; default = false; }
        public bool applying { get; private set; default = false; }

        private Gee.ArrayList<PrefCategoryItem> all_categories = new Gee.ArrayList<PrefCategoryItem> ();
        private bool pending_clear_confirmations = false;
        private bool syncing_fetch = false;

        public PrefsViewModel (AppServices services) {
            Object (services: services);
        }

        construct {
            categories = new GLib.ListStore (typeof (PrefCategoryItem));
            saved_credentials = new GLib.ListStore (typeof (StoredCredential));
            low_level_rows = new GLib.ListStore (typeof (LowLevelPrefRow));

            git_version_status = _("Checking git...");
            ssh_agent_status = _("Checking SSH agent...");
            claude_version_status = _("Not checked");
            codex_version_status = _("Not checked (experimental)");

            all_categories.add (new PrefCategoryItem ("ui", _("User Interface"), _("Appearance, fonts, localization & file interaction")));
            all_categories.add (new PrefCategoryItem ("editors", _("Built-In Text Editors"), _("Tab width, diff context & whitespace")));
            all_categories.add (new PrefCategoryItem ("commands", _("Commands"), _("Pull, fetch, safety, log order & worktrees")));
            all_categories.add (new PrefCategoryItem ("git_exe", _("Git Executable"), _("Path & Git >= 2.38 check")));
            all_categories.add (new PrefCategoryItem ("git_config", _("Git Config"), _("Global ~/.gitconfig settings")));
            all_categories.add (new PrefCategoryItem ("auth", _("Authentication"), _("Saved credentials & SSH agent")));
            all_categories.add (new PrefCategoryItem ("ai", _("AI Integration"), _("Claude · Codex providers & worktrees"), _("Off by default")));
            all_categories.add (new PrefCategoryItem ("privacy", _("Privacy"), _("Network auto-fetch & AI consent/transcripts")));
            all_categories.add (new PrefCategoryItem ("low_level", _("Low-level Properties"), _("All GSettings keys & defaults")));

            load_draft_from_settings ();
            filter_categories ("");
            selected_category = categories.get_item (0) as PrefCategoryItem;

            notify["search-query"].connect (() => { filter_categories (search_query); });
            notify["date-format-index"].connect (update_datetime_preview);
            notify["time-format-index"].connect (update_datetime_preview);
            notify["global-user-email"].connect (validate);
            notify["tab-width"].connect (validate);
            notify["diff-context-lines"].connect (validate);
            notify["max-diff-mib"].connect (validate);
            notify["auto-fetch-minutes"].connect (() => {
                if (!syncing_fetch) {
                    syncing_fetch = true;
                    auto_fetch_enabled = (auto_fetch_minutes > 0);
                    syncing_fetch = false;
                }
                validate ();
            });
            notify["auto-fetch-enabled"].connect (() => {
                if (!syncing_fetch) {
                    syncing_fetch = true;
                    if (!auto_fetch_enabled) {
                        auto_fetch_minutes = 0;
                    } else if (auto_fetch_minutes <= 0) {
                        auto_fetch_minutes = 10;
                    }
                    syncing_fetch = false;
                }
                validate ();
            });
            notify["ai-worktree-root"].connect (validate);
            notify["worktree-location-index"].connect (on_worktree_choice_changed);
            notify["worktree-root"].connect (on_worktree_choice_changed);
            notify["worktree-name-pattern"].connect (on_worktree_choice_changed);
            notify["git-valid"].connect (validate);

            update_datetime_preview ();
            update_worktree_preview ();
            rebuild_low_level_rows ();
            validate ();
        }

        public void load_draft_from_settings () {
            var s = services.settings;
            theme_index = index_of_str (WelcomeWizardViewModel.THEMES, s.window_theme, 0);
            main_window_index = (s.main_window_style == MainWindowStyle.LOG) ? 1
                : (s.main_window_style == MainWindowStyle.WORKING_TREE ? 2 : 0);
            dblclick_index = index_of_str ({ "diff", "open", "stage" }, s.double_click_action, 0);
            filename_match_index = index_of_str ({ "insensitive", "exact", "smart" }, s.filename_matching, 1);
            date_format_index = index_of_str ({ "iso", "us", "eu", "relative" }, s.date_format, 0);
            time_format_index = (s.time_format == "12h") ? 1 : 0;
            suppressed_confirmations_count = s.suppressed_confirmations_count ();
            interface_font_family = s.interface_font_family;
            interface_font_size = s.interface_font_size;
            code_font_family = s.code_font_family;
            code_font_size = s.code_font_size;
            code_line_spacing = s.code_line_spacing;

            tab_width = s.tab_width;
            diff_word_wrap = s.diff_word_wrap;
            diff_compact = s.diff_compact;
            initial_diff_compact = s.diff_compact;
            diff_context_lines = s.diff_context_lines;
            diff_whitespace_index = (uint) s.diff_whitespace;
            max_diff_mib = int.max (1, s.max_diff_bytes / (1024 * 1024));

            pull_strategy_index = (uint) s.pull_strategy;
            syncing_fetch = true;
            auto_fetch_minutes = s.auto_fetch_minutes;
            auto_fetch_enabled = (s.auto_fetch_minutes > 0);
            syncing_fetch = false;
            confirm_destructive = s.confirm_destructive;
            submodule_auto_update_index = (uint) s.submodule_auto_update;
            log_order_index = (s.log_order == LogOrder.DATE) ? 1 : 0;
            untracked_mode_index = (uint) s.show_untracked;
            worktree_location_index = (uint) s.worktree_location;
            worktree_root = s.worktree_root;
            worktree_name_pattern = s.worktree_name_pattern;
            worktree_after_create_index = (uint) s.worktree_after_create;

            git_path = s.git_path;

            claude_enabled = s.is_provider_enabled ("claude");
            codex_enabled = s.is_provider_enabled ("codex");
            claude_path = s.ai_claude_path;
            codex_path = s.ai_codex_path;
            default_provider_index = (s.ai_default_provider == "codex") ? 1 : 0;
            default_claude_model = s.get_default_model ("claude") ?? "sonnet";
            default_codex_model = s.get_default_model ("codex") ?? "o4-mini";
            default_effort_index = AgentSessionViewModel.index_for_effort (AgentEffort.from_id (s.ai_default_effort));
            default_sandbox_index = AgentSessionViewModel.index_for_sandbox (AgentSandboxMode.from_id (s.ai_default_sandbox));
            ai_worktree_root = s.ai_worktree_root;
            var confirmed_n = s.get_strv_setting ("ai-confirmed-presets").length;
            confirmed_presets_summary = ngettext ("%d confirmed preset", "%d confirmed presets", confirmed_n).printf (confirmed_n);
            pending_clear_confirmations = false;
        }

        public async void load_external_state_async (GLib.Cancellable? c = null) {
            loading_external = true;
            try {
                yield detect_git_async (c);
                if (c != null && c.is_cancelled ()) return;
                yield load_global_config_async (c);
                if (c != null && c.is_cancelled ()) return;
                yield refresh_auth_async (c);
                if (c != null && c.is_cancelled ()) return;
                // Only probe enabled providers automatically; disabled providers stay untouched.
                if (claude_enabled) {
                    yield detect_provider_async (AgentProviderId.CLAUDE_CODE, c);
                }
                if (codex_enabled) {
                    yield detect_provider_async (AgentProviderId.CODEX, c);
                }
            } finally {
                loading_external = false;
            }
        }

        public void filter_categories (string query) {
            string q = query.down ().strip ();
            var next = new Gee.ArrayList<GLib.Object> ();
            string? cur_id = selected_category != null ? selected_category.id : null;
            PrefCategoryItem? keep = null;
            foreach (var cat in all_categories) {
                if (q == "" || cat.title.down ().contains (q) || cat.subtitle.down ().contains (q)) {
                    next.add (cat);
                    if (cat.id == cur_id) {
                        keep = cat;
                    }
                }
            }
            categories.splice (0, categories.get_n_items (), next.to_array ());
            if (keep != null) {
                selected_category = keep;
            } else if (next.size > 0) {
                selected_category = next[0] as PrefCategoryItem;
            } else {
                selected_category = null;
            }
        }

        public async void detect_git_async (GLib.Cancellable? c = null) {
            string bin = git_path.strip () != "" ? git_path.strip () : GitRunner.default_git_command ();
            if (bin.contains ("/") && !GLib.FileUtils.test (bin, GLib.FileTest.IS_EXECUTABLE)) {
                git_valid = false;
                git_version_status = "Executable not found: %s".printf (bin);
                validate ();
                return;
            }
            try {
                var launcher = new GLib.SubprocessLauncher (
                    GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
                );
                launcher.setenv ("GIT_TERMINAL_PROMPT", "0", true);
                var launch = GitLaunch.resolve (bin);
                launch.apply (launcher);
                var p = launcher.spawnv ({ launch.exe, "--version" });
                string? out_s = null;
                string? err_s = null;
                yield p.communicate_utf8_async (null, c, out out_s, out err_s);
                if (!p.get_successful ()) {
                    git_valid = false;
                    git_version_status = "Failed to run %s --version".printf (bin);
                    validate ();
                    return;
                }
                string raw = (out_s ?? "").strip ();
                var ver = GitVersion.parse (raw);
                if (ver == null || !ver.at_least (2, 38, 0)) {
                    git_valid = false;
                    git_version_status = "%s — requires Git 2.38 or later".printf (raw);
                } else {
                    git_valid = true;
                    git_version_status = "%s (%s)".printf (raw, bin);
                }
            } catch (GLib.Error e) {
                git_valid = false;
                git_version_status = "Error: %s".printf (e.message);
            }
            validate ();
        }

        public async void load_global_config_async (GLib.Cancellable? c = null) {
            try {
                var cfg = yield services.backend.global_config (c);
                loaded_user_name = cfg.get_string ("user.name") ?? "";
                loaded_init_branch = cfg.get_string ("init.defaultbranch") ?? "";
                loaded_pull_rebase = cfg.get_string ("pull.rebase") ?? "";
                loaded_core_autocrlf = cfg.get_string ("core.autocrlf") ?? "";
                loaded_http_proxy = cfg.get_string ("http.proxy") ?? "";
                loaded_user_email = cfg.get_string ("user.email") ?? "";

                global_user_name = loaded_user_name;
                global_user_email = loaded_user_email;
                global_init_branch = loaded_init_branch;
                global_pull_rebase = loaded_pull_rebase;
                global_core_autocrlf = loaded_core_autocrlf;
                global_http_proxy = loaded_http_proxy;

                var origins = new Gee.ArrayList<string> ();
                foreach (var e in cfg.entries) {
                    if (e.origin != "" && !origins.contains (e.origin)) {
                        origins.add (e.origin);
                    }
                }
                global_config_origins = origins.size > 0
                    ? _("Origin: %s").printf (string.joinv (", ", origins.to_array ()))
                    : _("Origin: ~/.gitconfig (not created yet)");
            } catch (GLib.Error e) {
                global_config_origins = _("Unable to read global git config: %s").printf (e.message);
            }
            validate ();
        }

        public async void refresh_auth_async (GLib.Cancellable? c = null) {
            try {
                var items = yield services.credentials.list_saved (c);
                saved_credentials.splice (0, saved_credentials.get_n_items (), items.to_array ());
            } catch (GLib.Error e) {
                saved_credentials.remove_all ();
            }
            ssh_agent_status = yield CredentialService.check_ssh_agent_status (c);
        }

        public async void remove_credential_async (StoredCredential cred, GLib.Cancellable? c = null) {
            try {
                yield services.credentials.erase (
                    cred.protocol, cred.host, cred.path, cred.username, c
                );
                yield refresh_auth_async (c);
            } catch (GLib.Error e) {
            }
        }

        public async void detect_provider_async (AgentProviderId prov_id, GLib.Cancellable? c = null) {
            string custom = (prov_id == AgentProviderId.CLAUDE_CODE) ? claude_path : codex_path;
            var desc = yield services.agents.provider_for (prov_id).detect (custom, c);
            if (prov_id == AgentProviderId.CLAUDE_CODE) {
                claude_version_status = desc.available
                    ? "%s (%s)".printf (desc.version ?? _("installed"), desc.resolved_path ?? "PATH")
                    : (desc.error_message ?? _("Not installed"));
            } else {
                string base_txt = desc.available
                    ? "%s (%s)".printf (desc.version ?? _("installed"), desc.resolved_path ?? "PATH")
                    : (desc.error_message ?? _("Not installed"));
                /* TRANSLATORS: %s is the Codex CLI status or version. */
                codex_version_status = _("%s · Experimental").printf (base_txt);
            }
        }

        /** Puts the interface font draft back to the built-in font and size. */
        public void reset_interface_font () {
            interface_font_family = "";
            interface_font_size = SettingsService.DEFAULT_FONT_SIZE;
        }

        /** Puts the code font draft back to the built-in monospace font and size. */
        public void reset_code_font () {
            code_font_family = "";
            code_font_size = SettingsService.DEFAULT_FONT_SIZE;
            code_line_spacing = 1.0;
        }

        public void request_restore_confirmations () {
            pending_clear_confirmations = true;
            suppressed_confirmations_count = 0;
        }

        public void forget_confirmed_presets () {
            services.settings.set_strv_setting ("ai-confirmed-presets", {});
            confirmed_presets_summary = ngettext ("%d confirmed preset", "%d confirmed presets", 0).printf (0);
        }

        public int clear_agent_transcripts () {
            return services.agents.clear_all_transcripts ();
        }

        public void reset_low_level_key (string key) {
            var s = services.settings;
            switch (key) {
                case "git-path": s.git_path = ""; break;
                case "window-theme": s.window_theme = "dark"; break;
                case "main-window-style":
                    s.main_window_style = MainWindowStyle.STANDARD;
                    s.last_main_window = "";
                    break;
                case "double-click-action": s.double_click_action = "diff"; break;
                case "filename-matching": s.filename_matching = "exact"; break;
                case "date-format": s.date_format = "iso"; break;
                case "time-format": s.time_format = "24h"; break;
                case "interface-font-family": s.interface_font_family = ""; break;
                case "interface-font-size": s.interface_font_size = SettingsService.DEFAULT_FONT_SIZE; break;
                case "code-font-family": s.code_font_family = ""; break;
                case "code-font-size": s.code_font_size = SettingsService.DEFAULT_FONT_SIZE; break;
                case "code-line-spacing": s.code_line_spacing = 1.0; break;
                case "tab-width": s.tab_width = 4; break;
                case "diff-word-wrap": s.diff_word_wrap = false; break;
                case "diff-compact": s.diff_compact = true; break;
                case "diff-context-lines": s.diff_context_lines = 3; break;
                case "diff-whitespace": s.diff_whitespace = DiffWhitespace.NONE; break;
                case "max-diff-bytes": s.max_diff_bytes = 16777216; break;
                case "pull-strategy": s.pull_strategy = PullStrategy.MERGE; break;
                case "auto-fetch-minutes": s.auto_fetch_minutes = 0; break;
                case "confirm-destructive": s.confirm_destructive = true; break;
                case "submodule-auto-update": s.submodule_auto_update = SubmoduleAutoUpdate.ASK; break;
                case "log-order": s.log_order = LogOrder.TOPO; break;
                case "show-untracked": s.show_untracked = UntrackedMode.ALL; break;
                case "ai-default-provider": s.ai_default_provider = "claude"; break;
                case "ai-default-effort": s.ai_default_effort = "medium"; break;
                case "ai-default-sandbox": s.ai_default_sandbox = "default"; break;
                case "ai-worktree-root": s.ai_worktree_root = ""; break;
                case "investigate-follow-renames": s.investigate_follow_renames = true; break;
                case "investigate-ignore-ws": s.investigate_ignore_ws = false; break;
                case "worktree-location": s.worktree_location = WorktreeLocation.NEXT_TO_REPO; break;
                case "worktree-root": s.worktree_root = ""; break;
                case "worktree-name-pattern": s.worktree_name_pattern = "{repo}-{branch}"; break;
                case "worktree-after-create": s.worktree_after_create = WorktreeAfterCreateMode.SWITCH_HERE; break;
                default: break;
            }
            load_draft_from_settings ();
            rebuild_low_level_rows ();
        }

        public void rebuild_low_level_rows () {
            var s = services.settings;
            var list = new Gee.ArrayList<GLib.Object> ();
            list.add (new LowLevelPrefRow ("window-theme", s.window_theme, "dark"));
            list.add (new LowLevelPrefRow ("main-window-style", s.main_window_style.screen_id (), "standard_history"));
            list.add (new LowLevelPrefRow ("double-click-action", s.double_click_action, "diff"));
            list.add (new LowLevelPrefRow ("filename-matching", s.filename_matching, "exact"));
            list.add (new LowLevelPrefRow ("date-format", s.date_format, "iso"));
            list.add (new LowLevelPrefRow ("time-format", s.time_format, "24h"));
            string def_size = SettingsService.DEFAULT_FONT_SIZE.to_string ();
            list.add (new LowLevelPrefRow ("interface-font-family", s.interface_font_family, ""));
            list.add (new LowLevelPrefRow ("interface-font-size", s.interface_font_size.to_string (), def_size));
            list.add (new LowLevelPrefRow ("code-font-family", s.code_font_family, ""));
            list.add (new LowLevelPrefRow ("code-font-size", s.code_font_size.to_string (), def_size));
            list.add (new LowLevelPrefRow ("code-line-spacing", "%.1f".printf (s.code_line_spacing), "1.0"));
            list.add (new LowLevelPrefRow ("tab-width", s.tab_width.to_string (), "4"));
            list.add (new LowLevelPrefRow ("diff-word-wrap", s.diff_word_wrap.to_string (), "false"));
            list.add (new LowLevelPrefRow ("diff-compact", s.diff_compact.to_string (), "true"));
            list.add (new LowLevelPrefRow ("diff-context-lines", s.diff_context_lines.to_string (), "3"));
            list.add (new LowLevelPrefRow ("max-diff-bytes", s.max_diff_bytes.to_string (), "16777216"));
            list.add (new LowLevelPrefRow ("auto-fetch-minutes", s.auto_fetch_minutes.to_string (), "0"));
            list.add (new LowLevelPrefRow ("confirm-destructive", s.confirm_destructive.to_string (), "true"));
            string sub_upd_str = s.submodule_auto_update == SubmoduleAutoUpdate.ALWAYS ? "always"
                : (s.submodule_auto_update == SubmoduleAutoUpdate.NEVER ? "never" : "ask");
            list.add (new LowLevelPrefRow ("submodule-auto-update", sub_upd_str, "ask"));
            list.add (new LowLevelPrefRow ("git-path", s.git_path, ""));
            list.add (new LowLevelPrefRow ("ai-providers-enabled", string.joinv (",", s.get_strv_setting ("ai-providers-enabled")), ""));
            list.add (new LowLevelPrefRow ("ai-default-provider", s.ai_default_provider, "claude"));
            list.add (new LowLevelPrefRow ("ai-default-effort", s.ai_default_effort, "medium"));
            list.add (new LowLevelPrefRow ("ai-default-sandbox", s.ai_default_sandbox, "default"));
            list.add (new LowLevelPrefRow ("ai-worktree-root", s.ai_worktree_root, ""));
            list.add (new LowLevelPrefRow ("investigate-follow-renames", s.investigate_follow_renames.to_string (), "true"));
            list.add (new LowLevelPrefRow ("investigate-ignore-ws", s.investigate_ignore_ws.to_string (), "false"));
            list.add (new LowLevelPrefRow ("worktree-location",
                s.worktree_location == WorktreeLocation.IN_FOLDER ? "in-folder" : "next-to-repo", "next-to-repo"));
            list.add (new LowLevelPrefRow ("worktree-root", s.worktree_root, ""));
            list.add (new LowLevelPrefRow ("worktree-name-pattern", s.worktree_name_pattern, "{repo}-{branch}"));
            string[] after_nicks = { "switch-here", "new-window", "stay" };
            list.add (new LowLevelPrefRow ("worktree-after-create",
                after_nicks[uint.min ((uint) s.worktree_after_create, 2)], "switch-here"));
            low_level_rows.splice (0, low_level_rows.get_n_items (), list.to_array ());
        }

        private void on_worktree_choice_changed () {
            update_worktree_preview ();
            validate ();
        }

        /* An example for the "feature/login" branch of a repository in ~/code/nogit. */
        private void update_worktree_preview () {
            string home = GLib.Environment.get_home_dir ();
            string? root = null;
            if (worktree_location_index == 1) {
                string r = worktree_root.strip ();
                if (r == "" || r == "~") {
                    root = r == "" ? GLib.Path.build_filename (home, "worktrees") : home;
                } else if (r.has_prefix ("~/")) {
                    root = GLib.Path.build_filename (home, r.substring (2));
                } else {
                    root = r;
                }
            }
            string pattern = worktree_name_pattern.strip () != "" ? worktree_name_pattern : "{repo}-{branch}";
            // Built like WorktreeService.suggest_path_for, without its "-2" for a folder that exists.
            string slug = WorktreeService.slug_for ("feature/login");
            string path = root != null
                ? GLib.Path.build_filename (root, "nogit", slug)
                : GLib.Path.build_filename (home, "code", WorktreeService.slug_for (pattern.replace ("{repo}", "nogit").replace ("{branch}", slug)));
            /* TRANSLATORS: Preferences, under the worktree folder choices; %s is an example folder. */
            worktree_path_preview = _("Example: %s").printf (Format.display_path (path));
        }

        public void validate () {
            if (!git_valid) {
                validation_error = git_version_status;
                can_apply = false;
                return;
            }
            string email = global_user_email.strip ();
            if (email != "" && (!email.contains ("@") || email.contains (" ") || email.has_prefix ("@") || email.has_suffix ("@"))) {
                validation_error = "Invalid email address '%s'.".printf (email);
                can_apply = false;
                return;
            }
            if (tab_width < 1 || tab_width > 16) {
                validation_error = "Tab width must be between 1 and 16.";
                can_apply = false;
                return;
            }
            if (diff_context_lines < 0 || diff_context_lines > 50) {
                validation_error = "Diff context lines must be between 0 and 50.";
                can_apply = false;
                return;
            }
            if (max_diff_mib < 1 || max_diff_mib > 256) {
                validation_error = "Max diff size must be between 1 and 256 MiB.";
                can_apply = false;
                return;
            }
            string wroot = worktree_root.strip ();
            if (worktree_location_index == 1 && wroot != "" && GLib.FileUtils.test (wroot, GLib.FileTest.EXISTS)
                && !GLib.FileUtils.test (wroot, GLib.FileTest.IS_DIR)) {
                validation_error = "Worktree folder '%s' is not a directory.".printf (wroot);
                can_apply = false;
                return;
            }
            if (worktree_location_index == 0 && worktree_name_pattern.strip () != ""
                && !worktree_name_pattern.contains ("{branch}")) {
                validation_error = "The worktree folder name must contain {branch}.";
                can_apply = false;
                return;
            }
            string wt = ai_worktree_root.strip ();
            if (wt != "" && GLib.FileUtils.test (wt, GLib.FileTest.EXISTS) &&
                !GLib.FileUtils.test (wt, GLib.FileTest.IS_DIR)) {
                validation_error = "Worktree root '%s' is not a directory.".printf (wt);
                can_apply = false;
                return;
            }
            validation_error = null;
            can_apply = true;
        }

        public async bool apply_async (GLib.Cancellable? c = null) {
            validate ();
            if (!can_apply) {
                return false;
            }
            applying = true;
            try {
                // Collect modified global git config writes and run sequentially on "__global__" lane
                string[] cfg_keys = {
                    "user.name",
                    "user.email",
                    "init.defaultBranch",
                    "pull.rebase",
                    "core.autocrlf",
                    "http.proxy"
                };
                string[] cfg_next = {
                    global_user_name.strip (),
                    global_user_email.strip (),
                    global_init_branch.strip (),
                    global_pull_rebase.strip (),
                    global_core_autocrlf.strip (),
                    global_http_proxy.strip ()
                };
                string[] cfg_old = {
                    loaded_user_name,
                    loaded_user_email,
                    loaded_init_branch,
                    loaded_pull_rebase,
                    loaded_core_autocrlf,
                    loaded_http_proxy
                };
                for (int i = 0; i < cfg_keys.length; i++) {
                    string key = cfg_keys[i];
                    string next_val = cfg_next[i];
                    string old_val = cfg_old[i];
                    if (next_val != old_val) {
                        try {
                            yield services.set_global_config (key, next_val != "" ? next_val : null, c);
                        } catch (GLib.Error e) {
                            validation_error = "Failed updating git config '%s': %s".printf (key, e.message);
                            return false;
                        }
                    }
                }
                loaded_user_name = global_user_name.strip ();
                loaded_user_email = global_user_email.strip ();
                loaded_init_branch = global_init_branch.strip ();
                loaded_pull_rebase = global_pull_rebase.strip ();
                loaded_core_autocrlf = global_core_autocrlf.strip ();
                loaded_http_proxy = global_http_proxy.strip ();

                // Apply GSettings draft cleanly
                var s = services.settings;
                s.window_theme = WelcomeWizardViewModel.THEMES[
                    theme_index < WelcomeWizardViewModel.THEMES.length ? theme_index : 0
                ];
                var chosen_style = main_window_index == 1 ? MainWindowStyle.LOG
                    : (main_window_index == 2 ? MainWindowStyle.WORKING_TREE : MainWindowStyle.STANDARD);
                if (chosen_style != s.main_window_style) {
                    // A newly chosen style opens next, not the type of the window closed last.
                    s.last_main_window = "";
                }
                s.main_window_style = chosen_style;
                string[] dbl_vals = { "diff", "open", "stage" };
                s.double_click_action = dbl_vals[dblclick_index < 3 ? dblclick_index : 0];
                string[] match_vals = { "insensitive", "exact", "smart" };
                s.filename_matching = match_vals[filename_match_index < 3 ? filename_match_index : 1];
                string[] df_vals = { "iso", "us", "eu", "relative" };
                s.date_format = df_vals[date_format_index < 4 ? date_format_index : 0];
                s.time_format = time_format_index == 1 ? "12h" : "24h";
                s.interface_font_family = interface_font_family.strip ();
                s.interface_font_size = interface_font_size.clamp (SettingsService.MIN_FONT_SIZE, SettingsService.MAX_FONT_SIZE);
                s.code_font_family = code_font_family.strip ();
                s.code_font_size = code_font_size.clamp (SettingsService.MIN_FONT_SIZE, SettingsService.MAX_FONT_SIZE);
                s.code_line_spacing = code_line_spacing.clamp (SettingsService.MIN_LINE_SPACING, SettingsService.MAX_LINE_SPACING);
                if (pending_clear_confirmations) {
                    s.reset_suppressed_confirmations ();
                    pending_clear_confirmations = false;
                }

                s.tab_width = tab_width;
                s.diff_word_wrap = diff_word_wrap;
                if (diff_compact != initial_diff_compact) {
                    s.diff_compact = diff_compact;
                    initial_diff_compact = diff_compact;
                }
                s.diff_context_lines = diff_context_lines;
                s.diff_whitespace = (DiffWhitespace) diff_whitespace_index;
                s.max_diff_bytes = max_diff_mib * 1024 * 1024;

                s.pull_strategy = (PullStrategy) pull_strategy_index;
                s.auto_fetch_minutes = auto_fetch_minutes;
                s.confirm_destructive = confirm_destructive;
                s.submodule_auto_update = (SubmoduleAutoUpdate) submodule_auto_update_index;
                s.log_order = (log_order_index == 1) ? LogOrder.DATE : LogOrder.TOPO;
                s.show_untracked = (UntrackedMode) untracked_mode_index;
                s.worktree_location = worktree_location_index == 1 ? WorktreeLocation.IN_FOLDER : WorktreeLocation.NEXT_TO_REPO;
                s.worktree_root = worktree_root.strip ();
                s.worktree_name_pattern = worktree_name_pattern.strip () != "" ? worktree_name_pattern.strip () : "{repo}-{branch}";
                s.worktree_after_create = (WorktreeAfterCreateMode) uint.min (worktree_after_create_index, 2);

                s.git_path = git_path.strip ();

                s.set_provider_enabled ("claude", claude_enabled);
                s.set_provider_enabled ("codex", codex_enabled);
                s.ai_claude_path = claude_path.strip ();
                s.ai_codex_path = codex_path.strip ();
                s.ai_default_provider = (default_provider_index == 1) ? "codex" : "claude";
                s.set_default_model ("claude", default_claude_model.strip ());
                s.set_default_model ("codex", default_codex_model.strip ());
                s.ai_default_effort = AgentSessionViewModel.effort_from_index ((int) default_effort_index).to_id ();
                s.ai_default_sandbox = AgentSessionViewModel.sandbox_from_index ((int) default_sandbox_index).to_id ();
                s.ai_worktree_root = ai_worktree_root.strip ();

                rebuild_low_level_rows ();
                return true;
            } finally {
                applying = false;
            }
        }

        /** True when the draft differs from the saved settings (checked on Run Setup Again…). */
        public bool has_unapplied_changes () {
            var s = services.settings;
            return theme_index != index_of_str (WelcomeWizardViewModel.THEMES, s.window_theme, 0)
                || main_window_index != (uint) s.main_window_style
                || git_path.strip () != s.git_path.strip();
        }

        public void discard () {
            load_draft_from_settings ();
            global_user_name = loaded_user_name;
            global_user_email = loaded_user_email;
            global_init_branch = loaded_init_branch;
            global_pull_rebase = loaded_pull_rebase;
            global_core_autocrlf = loaded_core_autocrlf;
            global_http_proxy = loaded_http_proxy;
            validate ();
        }

        private void update_datetime_preview () {
            string d = (date_format_index == 1) ? "12/08/2026"
                : (date_format_index == 2 ? "08.12.2026"
                : (date_format_index == 3 ? _("2 hours ago") : "2026-12-08"));
            string t = (time_format_index == 1) ? "02:35 PM" : "14:35";
            live_datetime_preview = _("Example: %s %s").printf (d, t);
        }

        private static uint index_of_str (string[] arr, string val, uint fallback) {
            for (uint i = 0; i < arr.length; i++) {
                if (arr[i] == val) {
                    return i;
                }
            }
            return fallback;
        }
    }
}
