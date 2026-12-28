using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    /** Main window opened for a repository (chosen in the welcome wizard). */
    public enum MainWindowStyle {
        STANDARD,
        LOG,
        WORKING_TREE;

        public string screen_id () {
            switch (this) {
                case LOG: return "log_window";
                case WORKING_TREE: return "working_tree_window";
                default: return "standard_history";
            }
        }
    }

    public enum PullStrategy {
        MERGE,
        REBASE,
        FF_ONLY
    }

    public enum SubmoduleAutoUpdate {
        ASK,
        ALWAYS,
        NEVER
    }

    /** Where new worktrees go (D2): next to the repository, or under one folder. */
    public enum WorktreeLocation {
        /** `../<name pattern>` beside the main worktree. */
        NEXT_TO_REPO,
        /** `<worktree-root>/<repo>/<branch>`. */
        IN_FOLDER
    }

    /** What the New Worktree dialog does afterwards, by default. */
    public enum WorktreeAfterCreateMode {
        SWITCH_HERE,
        NEW_WINDOW,
        STAY
    }

    /**
     * Application settings backed by GSettings (`dev.nogit.NoGit`), with safe fallback
     * to in-memory defaults when the schema is not installed or unavailable.
     */
    public class SettingsService : GLib.Object {
        public const int MAX_RECENT_MESSAGES = 20;
        /** Default interface and code font size in CSS pixels (matches the stylesheet). */
        public const int DEFAULT_FONT_SIZE = 15;
        public const int MIN_FONT_SIZE = 8;
        public const int MAX_FONT_SIZE = 32;
        public const double MIN_LINE_SPACING = 1.0;
        public const double MAX_LINE_SPACING = 2.5;

        public string git_path { get; set; default = ""; }
        public int diff_context_lines { get; set; default = 3; }
        public DiffWhitespace diff_whitespace { get; set; default = DiffWhitespace.NONE; }
        public bool diff_word_wrap { get; set; default = false; }
        public bool diff_compact { get; set; default = true; }
        public int tab_width { get; set; default = 4; }
        public int max_diff_bytes { get; set; default = 16777216; }
        public LogOrder log_order { get; set; default = LogOrder.TOPO; }
        public UntrackedMode show_untracked { get; set; default = UntrackedMode.ALL; }
        public PullStrategy pull_strategy { get; set; default = PullStrategy.MERGE; }
        public int auto_fetch_minutes { get; set; default = 0; }
        public bool confirm_destructive { get; set; default = true; }
        public SubmoduleAutoUpdate submodule_auto_update { get; set; default = SubmoduleAutoUpdate.ASK; }
        public string window_theme { get; set; default = "dark"; }
        public bool first_run_completed { get; set; default = false; }
        public MainWindowStyle main_window_style { get; set; default = MainWindowStyle.STANDARD; }
        /** Screen id of the main window closed last ("" when none); see main_screen_id. */
        public string last_main_window { get; set; default = ""; }
        public bool main_window_maximized { get; set; default = false; }
        public int main_window_width { get; set; default = -1; }
        public int main_window_height { get; set; default = -1; }
        public string date_format { get; set; default = "iso"; }
        public string time_format { get; set; default = "24h"; }
        public string double_click_action { get; set; default = "diff"; }
        public string filename_matching { get; set; default = "exact"; }
        public string ai_claude_path { get; set; default = ""; }
        public string ai_codex_path { get; set; default = ""; }
        public string ai_default_provider { get; set; default = "claude"; }
        public string ai_default_effort { get; set; default = "medium"; }
        public string ai_default_sandbox { get; set; default = "default"; }
        public string ai_worktree_root { get; set; default = ""; }
        public bool investigate_follow_renames { get; set; default = true; }
        public bool investigate_ignore_ws { get; set; default = false; }
        public bool toolbar_show_text { get; set; default = true; }
        /** Repositories panel: linked worktrees show under their repository. */
        public bool repos_group_by_worktree { get; set; default = true; }
        public WorktreeLocation worktree_location { get; set; default = WorktreeLocation.NEXT_TO_REPO; }
        /** The folder for {@link WorktreeLocation.IN_FOLDER}; "" = `~/worktrees`. */
        public string worktree_root { get; set; default = ""; }
        /** The folder name of a worktree next to the repository: `{repo}` and `{branch}` are replaced. */
        public string worktree_name_pattern { get; set; default = "{repo}-{branch}"; }
        public WorktreeAfterCreateMode worktree_after_create { get; set; default = WorktreeAfterCreateMode.SWITCH_HERE; }

        /** The folder new worktrees go under, or null to put them next to the repository. */
        public string? effective_worktree_root () {
            if (worktree_location != WorktreeLocation.IN_FOLDER) {
                return null;
            }
            string root = worktree_root.strip ();
            string home = GLib.Environment.get_home_dir ();
            if (root == "~") {
                return home;
            }
            if (root.has_prefix ("~/")) {
                return GLib.Path.build_filename (home, root.substring (2));
            }
            // Not the agents' folder: worktrees there count as agent worktrees.
            return root != "" ? root : GLib.Path.build_filename (home, "worktrees");
        }
        /** Interface font family ("" = the stylesheet's built-in font). */
        public string interface_font_family { get; set; default = ""; }
        /** Interface font size in CSS pixels. */
        public int interface_font_size { get; set; default = DEFAULT_FONT_SIZE; }
        /** Code font family ("" = the stylesheet's built-in monospace font). */
        public string code_font_family { get; set; default = ""; }
        /** Code font size in CSS pixels. */
        public int code_font_size { get; set; default = DEFAULT_FONT_SIZE; }
        /** Code line height as a multiple of the code font's normal line height. */
        public double code_line_spacing { get; set; default = 1.0; }

        private string[] _suppressed_confirmations_fb = {};
        private string[] _ai_providers_enabled_fb = {};
        private string[] _ai_confirmed_presets_fb = {};
        private Gee.HashMap<string, string> _ai_default_model_fb = new Gee.HashMap<string, string> ();
        private string[] _toolbar_classic_fb = {};
        private string[] _toolbar_std_history_fb = {};
        private string[] _toolbar_std_local_fb = {};

        private Gee.ArrayList<string> _recent_commit_messages = new Gee.ArrayList<string> ();
        public Gee.List<string> recent_commit_messages {
            owned get { return _recent_commit_messages.read_only_view; }
        }

        public bool using_fallback { get; private set; default = false; }
        /** Why settings are in memory (folders searched), or null when GSettings is in use. */
        public string? fallback_reason { get; private set; default = null; }
        private GLib.Settings? gsettings = null;
        private bool syncing_messages = false;
        private Gee.HashMap<string, string> fallback_drafts = new Gee.HashMap<string, string> ();

        public signal void changed (string key);

        public SettingsService (string? schema_dir = null, GLib.SettingsBackend? backend = null) {
            GLib.SettingsSchema? schema = lookup_schema (schema_dir);
            if (schema == null) {
                using_fallback = true;
                fallback_reason = "GSettings schema '%s' not found in: %s".printf (
                    NoGit.Core.APP_ID,
                    string.joinv (", ", schema_search_dirs (schema_dir))
                );
                GLib.message ("%s; settings are kept in memory only", fallback_reason);
                connect_fallback_notifications ();
                return;
            }

            gsettings = new GLib.Settings.full (schema, backend, null);
            bind_all ();
            load_recent_messages ();
            gsettings.changed.connect (on_gsettings_changed);
        }

        /**
         * Folders searched for the schema, in the order of lookup_schema: the explicit argument and
         * `NOGIT_SCHEMA_DIR` first, then the default GSettings source (`GSETTINGS_SCHEMA_DIR`,
         * `XDG_DATA_DIRS`), then the installed folder, then the build tree (only when no schema
         * location was set explicitly). The default source is not a folder, so it is only named in
         * the fallback message.
         */
        public static string[] schema_search_dirs (string? explicit_dir) {
            var dirs = new Gee.ArrayList<string> ();
            foreach (string d in user_schema_dirs (explicit_dir)) {
                dirs.add (d);
            }
            foreach (string d in installed_schema_dirs (explicit_dir)) {
                dirs.add (d);
            }
            return dirs.to_array ();
        }

        /* Explicit argument and NOGIT_SCHEMA_DIR: a developer's or a test's own schema. */
        private static string[] user_schema_dirs (string? explicit_dir) {
            var dirs = new Gee.ArrayList<string> ();
            if (explicit_dir != null && explicit_dir != "") {
                dirs.add (explicit_dir);
            }
            unowned string? env_dir = GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR");
            if (env_dir != null && env_dir != "") {
                dirs.add (env_dir);
            }
            return dirs.to_array ();
        }

        /*
         * The installed schema folder (NOGIT_INSTALLED_SCHEMA_DIR overrides it, for packagers and
         * tests), then the build tree when no other location was set.
         */
        private static string[] installed_schema_dirs (string? explicit_dir) {
            var dirs = new Gee.ArrayList<string> ();
            unowned string? installed_override = GLib.Environment.get_variable ("NOGIT_INSTALLED_SCHEMA_DIR");
            dirs.add ((installed_override != null && installed_override != "")
                ? installed_override : NoGit.Core.InstallPaths.schema_dir ());
            unowned string? gs_dir = GLib.Environment.get_variable ("GSETTINGS_SCHEMA_DIR");
            bool explicit_set = (explicit_dir != null && explicit_dir != "")
                || user_schema_dirs (null).length > 0
                || (gs_dir != null && gs_dir != "");
            if (!explicit_set && GLib.FileUtils.test (NoGit.Core.BUILD_SCHEMA_DIR, GLib.FileTest.IS_DIR)) {
                dirs.add (NoGit.Core.BUILD_SCHEMA_DIR);
            }
            return dirs.to_array ();
        }

        private static GLib.SettingsSchema? lookup_schema (string? explicit_dir) {
            foreach (string dir in user_schema_dirs (explicit_dir)) {
                var from_dir = try_schema_from_dir (dir);
                if (from_dir != null) {
                    return from_dir;
                }
            }

            // The default source (GSETTINGS_SCHEMA_DIR, XDG_DATA_DIRS) comes before the installed
            // folder, so a developer's schema is not shadowed by an older installed one.
            unowned GLib.SettingsSchemaSource? def_src = GLib.SettingsSchemaSource.get_default ();
            if (def_src != null) {
                var found = def_src.lookup (NoGit.Core.APP_ID, true);
                if (found != null) {
                    return found;
                }
            }

            foreach (string dir in installed_schema_dirs (explicit_dir)) {
                var from_dir = try_schema_from_dir (dir);
                if (from_dir != null) {
                    return from_dir;
                }
            }

            return null;
        }

        /** Writes pending GSettings changes to the backend now (called on application shutdown). */
        /**
         * The main window to open for a repository: the type of the main window closed last, else
         * the preferred style (Preferences and the welcome wizard clear the last one).
         */
        public string main_screen_id () {
            switch (last_main_window) {
                case "log_window":
                case "working_tree_window":
                case "standard_history":
                case "standard_local_files":
                case "standard_agents":
                    return last_main_window;
                default:
                    return main_window_style.screen_id ();
            }
        }

        public void sync () {
            GLib.Settings.sync ();
        }

        private static GLib.SettingsSchema? try_schema_from_dir (string dir) {
            if (!GLib.FileUtils.test (dir, GLib.FileTest.IS_DIR)) {
                return null;
            }
            try {
                var src = new GLib.SettingsSchemaSource.from_directory (dir, null, false);
                return src.lookup (NoGit.Core.APP_ID, false);
            } catch (GLib.Error e) {
                return null;
            }
        }

        private void bind_all () {
            bind_key ("git-path");
            bind_key ("diff-context-lines");
            bind_key ("diff-whitespace");
            bind_key ("diff-word-wrap");
            bind_key ("diff-compact");
            bind_key ("tab-width");
            bind_key ("max-diff-bytes");
            bind_key ("log-order");
            bind_key ("show-untracked");
            bind_key ("pull-strategy");
            bind_key ("auto-fetch-minutes");
            bind_key ("confirm-destructive");
            bind_key ("submodule-auto-update");
            bind_key ("window-theme");
            bind_key ("first-run-completed");
            bind_key ("main-window-style");
            bind_key ("last-main-window");
            bind_key ("main-window-maximized");
            bind_key ("main-window-width");
            bind_key ("main-window-height");
            bind_key ("date-format");
            bind_key ("time-format");
            bind_key ("double-click-action");
            bind_key ("filename-matching");
            bind_key ("ai-claude-path");
            bind_key ("ai-codex-path");
            bind_key ("ai-default-provider");
            bind_key ("ai-default-effort");
            bind_key ("ai-default-sandbox");
            bind_key ("ai-worktree-root");
            bind_key ("investigate-follow-renames");
            bind_key ("investigate-ignore-ws");
            bind_key ("toolbar-show-text");
            bind_key ("repos-group-by-worktree");
            bind_key ("worktree-location");
            bind_key ("worktree-root");
            bind_key ("worktree-name-pattern");
            bind_key ("worktree-after-create");
            bind_key ("interface-font-family");
            bind_key ("interface-font-size");
            bind_key ("code-font-family");
            bind_key ("code-font-size");
            bind_key ("code-line-spacing");
        }

        /*
         * Binds the property of the same name to `key`. A key the schema lacks (an older schema
         * installed system-wide, found before the build tree's) stays in memory instead of aborting.
         */
        private void bind_key (string key) {
            if (!gsettings.settings_schema.has_key (key)) {
                GLib.debug ("GSettings schema has no key '%s'; it is kept in memory only", key);
                // Still report changes to it, as the fallback does for every key.
                notify[key].connect (() => { changed (key); });
                return;
            }
            gsettings.bind (key, this, key, GLib.SettingsBindFlags.DEFAULT);
        }

        private void connect_fallback_notifications () {
            notify.connect ((pspec) => {
                changed (pspec.name);
            });
        }

        private void on_gsettings_changed (string key) {
            if (key == "recent-commit-messages" && !syncing_messages) {
                load_recent_messages ();
            }
            changed (key);
        }

        private void load_recent_messages () {
            _recent_commit_messages.clear ();
            if (gsettings == null) {
                return;
            }
            string[] arr = gsettings.get_strv ("recent-commit-messages");
            foreach (unowned string s in arr) {
                _recent_commit_messages.add (s);
            }
        }

        public void add_commit_message (string message) {
            string trimmed = message.strip ();
            if (trimmed.length == 0) {
                return;
            }
            _recent_commit_messages.remove (trimmed);
            _recent_commit_messages.insert (0, trimmed);
            while (_recent_commit_messages.size > MAX_RECENT_MESSAGES) {
                _recent_commit_messages.remove_at (_recent_commit_messages.size - 1);
            }
            if (gsettings != null) {
                syncing_messages = true;
                var arr = new string[_recent_commit_messages.size];
                for (int i = 0; i < _recent_commit_messages.size; i++) {
                    arr[i] = _recent_commit_messages.get (i);
                }
                gsettings.set_strv ("recent-commit-messages", arr);
                syncing_messages = false;
            } else {
                changed ("recent-commit-messages");
            }
        }

        public string get_commit_draft (string repo_key) {
            if (repo_key == "") {
                return "";
            }
            if (gsettings == null) {
                return fallback_drafts.has_key (repo_key) ? fallback_drafts.get (repo_key) : "";
            }
            var dict = gsettings.get_value ("commit-drafts");
            string? val = null;
            if (dict.lookup (repo_key, "s", out val)) {
                return val ?? "";
            }
            return "";
        }

        public void set_commit_draft (string repo_key, string message) {
            if (repo_key == "") {
                return;
            }
            if (gsettings == null) {
                if (message.strip () == "") {
                    fallback_drafts.unset (repo_key);
                } else {
                    fallback_drafts.set (repo_key, message);
                }
                changed ("commit-drafts");
                return;
            }
            var builder = new GLib.VariantBuilder (new GLib.VariantType ("a{ss}"));
            var cur = gsettings.get_value ("commit-drafts");
            var iter = cur.iterator ();
            string? k = null;
            string? v = null;
            while (iter.next ("{ss}", out k, out v)) {
                if (k != null && k != repo_key && v != null && v != "") {
                    builder.add ("{ss}", k, v);
                }
            }
            if (message.strip () != "") {
                builder.add ("{ss}", repo_key, message);
            }
            gsettings.set_value ("commit-drafts", builder.end ());
        }

        /** Layout keys: "classic", "standard-history", "standard-local-files". */
        public string[] get_toolbar_layout (string toolbar_key) {
            return get_strv_setting ("toolbar-items-" + toolbar_key);
        }

        public void set_toolbar_layout (string toolbar_key, string[] layout) {
            set_strv_setting ("toolbar-items-" + toolbar_key, layout);
        }

        public string[] get_strv_setting (string key) {
            if (gsettings == null) {
                switch (key) {
                    case "suppressed-confirmations":           return _suppressed_confirmations_fb;
                    case "ai-providers-enabled":               return _ai_providers_enabled_fb;
                    case "ai-confirmed-presets":               return _ai_confirmed_presets_fb;
                    case "toolbar-items-classic":              return _toolbar_classic_fb;
                    case "toolbar-items-standard-history":     return _toolbar_std_history_fb;
                    case "toolbar-items-standard-local-files": return _toolbar_std_local_fb;
                    default:                                   return {};
                }
            }
            return gsettings.get_strv (key);
        }

        public void set_strv_setting (string key, string[] values) {
            if (gsettings == null) {
                switch (key) {
                    case "suppressed-confirmations":           _suppressed_confirmations_fb = values; break;
                    case "ai-providers-enabled":               _ai_providers_enabled_fb = values; break;
                    case "ai-confirmed-presets":               _ai_confirmed_presets_fb = values; break;
                    case "toolbar-items-classic":              _toolbar_classic_fb = values; break;
                    case "toolbar-items-standard-history":     _toolbar_std_history_fb = values; break;
                    case "toolbar-items-standard-local-files": _toolbar_std_local_fb = values; break;
                    default: break;
                }
                changed (key);
                return;
            }
            gsettings.set_strv (key, values);
        }

        public bool is_confirmation_suppressed (string id) {
            if (id == "") {
                return false;
            }
            foreach (unowned string s in get_strv_setting ("suppressed-confirmations")) {
                if (s == id) {
                    return true;
                }
            }
            return false;
        }

        public void suppress_confirmation (string id) {
            if (id == "" || is_confirmation_suppressed (id)) {
                return;
            }
            string[] cur = get_strv_setting ("suppressed-confirmations");
            string[] next = new string[cur.length + 1];
            for (int i = 0; i < cur.length; i++) {
                next[i] = cur[i];
            }
            next[cur.length] = id;
            set_strv_setting ("suppressed-confirmations", next);
        }

        public void reset_suppressed_confirmations () {
            set_strv_setting ("suppressed-confirmations", {});
        }

        public int suppressed_confirmations_count () {
            return get_strv_setting ("suppressed-confirmations").length;
        }

        public bool is_provider_enabled (string provider_id) {
            string norm = provider_id.down ().strip ();
            if (norm == "") {
                return false;
            }
            foreach (unowned string s in get_strv_setting ("ai-providers-enabled")) {
                if (s == norm) {
                    return true;
                }
            }
            return false;
        }

        public void set_provider_enabled (string provider_id, bool enabled) {
            string norm = provider_id.down ().strip ();
            if (norm == "") {
                return;
            }
            string[] cur = get_strv_setting ("ai-providers-enabled");
            var list = new Gee.ArrayList<string> ();
            bool found = false;
            foreach (unowned string s in cur) {
                if (s == norm) {
                    found = true;
                    if (enabled) {
                        list.add (s);
                    }
                } else if (s != "") {
                    list.add (s);
                }
            }
            if (enabled && !found) {
                list.add (norm);
            }
            set_strv_setting ("ai-providers-enabled", list.to_array ());
        }

        public bool is_preset_confirmed (string preset_key) {
            if (preset_key == "") {
                return false;
            }
            foreach (unowned string s in get_strv_setting ("ai-confirmed-presets")) {
                if (s == preset_key) {
                    return true;
                }
            }
            return false;
        }

        public void mark_preset_confirmed (string preset_key) {
            if (preset_key == "" || is_preset_confirmed (preset_key)) {
                return;
            }
            string[] cur = get_strv_setting ("ai-confirmed-presets");
            string[] next = new string[cur.length + 1];
            for (int i = 0; i < cur.length; i++) {
                next[i] = cur[i];
            }
            next[cur.length] = preset_key;
            set_strv_setting ("ai-confirmed-presets", next);
        }

        public string? get_default_model (string provider_id) {
            string norm = provider_id.down ().strip ();
            if (norm == "") {
                return null;
            }
            if (gsettings == null) {
                return _ai_default_model_fb.get (norm);
            }
            var cur = gsettings.get_value ("ai-default-model");
            var iter = cur.iterator ();
            string? k = null;
            string? v = null;
            while (iter.next ("{ss}", out k, out v)) {
                if (k == norm) {
                    return v;
                }
            }
            return null;
        }

        public void set_default_model (string provider_id, string? model) {
            string norm = provider_id.down ().strip ();
            if (norm == "") {
                return;
            }
            if (gsettings == null) {
                if (model == null || model.strip () == "") {
                    _ai_default_model_fb.unset (norm);
                } else {
                    _ai_default_model_fb[norm] = model.strip ();
                }
                changed ("ai-default-model");
                return;
            }
            var builder = new GLib.VariantBuilder (new GLib.VariantType ("a{ss}"));
            var cur = gsettings.get_value ("ai-default-model");
            var iter = cur.iterator ();
            string? k = null;
            string? v = null;
            while (iter.next ("{ss}", out k, out v)) {
                if (k != null && k != norm && v != null && v != "") {
                    builder.add ("{ss}", k, v);
                }
            }
            if (model != null && model.strip () != "") {
                builder.add ("{ss}", norm, model.strip ());
            }
            gsettings.set_value ("ai-default-model", builder.end ());
        }
    }
}
