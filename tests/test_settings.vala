using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGitTests {

    private class BindingTarget : GLib.Object {
        public int context_lines { get; set; }
        public string git_path { get; set; default = ""; }
    }

    private static void test_defaults_and_read_write_and_binding () {
        string? schema_dir = Environment.get_variable ("GSETTINGS_SCHEMA_DIR");
        var backend = GLib.SettingsBackend.memory_settings_backend_new ();
        var settings = new SettingsService (schema_dir, backend);
        assert (!settings.using_fallback);

        // Verify schema defaults
        assert (settings.git_path == "");
        assert (settings.diff_context_lines == 3);
        assert (settings.diff_whitespace == DiffWhitespace.NONE);
        assert (settings.diff_word_wrap == false);
        assert (settings.diff_compact == true);
        assert (settings.tab_width == 4);
        assert (settings.max_diff_bytes == 16777216);
        assert (settings.log_order == LogOrder.TOPO);
        assert (settings.show_untracked == UntrackedMode.ALL);
        assert (settings.pull_strategy == PullStrategy.MERGE);
        assert (settings.auto_fetch_minutes == 0);
        assert (settings.confirm_destructive == true);
        assert (settings.tab_width == 4);
        assert (settings.window_theme == "dark");
        assert (settings.recent_commit_messages.size == 0);
        assert (settings.worktree_location == WorktreeLocation.NEXT_TO_REPO);
        assert (settings.worktree_root == "");
        assert (settings.worktree_name_pattern == "{repo}-{branch}");
        assert (settings.worktree_after_create == WorktreeAfterCreateMode.SWITCH_HERE);
        assert (settings.effective_worktree_root () == null);

        // Track `changed` signal
        var changed_keys = new Gee.ArrayList<string> ();
        settings.changed.connect ((key) => {
            changed_keys.add (key);
        });

        // Property binding
        var target = new BindingTarget ();
        settings.bind_property ("diff-context-lines", target, "context-lines", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
        settings.bind_property ("git-path", target, "git-path", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
        assert (target.context_lines == 3);

        // Set/get each type
        settings.git_path = "/usr/local/bin/git";
        assert (target.git_path == "/usr/local/bin/git");
        settings.diff_context_lines = 8;
        assert (target.context_lines == 8);
        settings.diff_whitespace = DiffWhitespace.IGNORE_ALL;
        settings.diff_word_wrap = true;
        settings.diff_compact = false;
        settings.tab_width = 2;
        settings.max_diff_bytes = 32768;
        settings.log_order = LogOrder.DATE;
        settings.show_untracked = UntrackedMode.NORMAL;
        settings.pull_strategy = PullStrategy.REBASE;
        settings.auto_fetch_minutes = 15;
        settings.confirm_destructive = false;
        settings.tab_width = 8;
        settings.window_theme = "light";
        settings.worktree_location = WorktreeLocation.IN_FOLDER;
        settings.worktree_root = "/srv/trees";
        settings.worktree_name_pattern = "{branch}";
        settings.worktree_after_create = WorktreeAfterCreateMode.NEW_WINDOW;
        // Written through to GSettings: a second service on the same backend reads them back.
        var again = new SettingsService (schema_dir, backend);
        assert (again.worktree_location == WorktreeLocation.IN_FOLDER);
        assert (again.worktree_root == "/srv/trees" && again.effective_worktree_root () == "/srv/trees");
        assert (again.worktree_name_pattern == "{branch}");
        assert (again.worktree_after_create == WorktreeAfterCreateMode.NEW_WINDOW);
        settings.worktree_root = "";
        assert (settings.effective_worktree_root () == GLib.Path.build_filename (GLib.Environment.get_home_dir (), "worktrees"));
        settings.worktree_root = "~/trees";
        assert (settings.effective_worktree_root () == GLib.Path.build_filename (GLib.Environment.get_home_dir (), "trees"));
        settings.worktree_root = "";

        settings.add_commit_message ("First msg");
        settings.add_commit_message ("Second msg");
        settings.add_commit_message ("First msg"); // dedup to MRU front
        assert (settings.recent_commit_messages.size == 2);
        assert (settings.recent_commit_messages.get (0) == "First msg");
        assert (settings.recent_commit_messages.get (1) == "Second msg");

        assert ("git-path" in changed_keys);
        assert ("diff-whitespace" in changed_keys);
        assert ("recent-commit-messages" in changed_keys);

        // A second SettingsService sharing the same memory backend sees the persisted values!
        var settings2 = new SettingsService (schema_dir, backend);
        assert (settings2.git_path == "/usr/local/bin/git");
        assert (settings2.diff_context_lines == 8);
        assert (settings2.diff_whitespace == DiffWhitespace.IGNORE_ALL);
        assert (settings2.diff_compact == false);
        assert (settings2.log_order == LogOrder.DATE);
        assert (settings2.pull_strategy == PullStrategy.REBASE);
        assert (settings2.recent_commit_messages.size == 2);

        // Stage 8 defaults & read/write
        assert (settings.date_format == "iso");
        assert (settings.time_format == "24h");
        assert (settings.double_click_action == "diff");
        assert (settings.filename_matching == "exact");
        assert (settings.tab_width == 8);   // set earlier in this test
        assert (settings.suppressed_confirmations_count () == 0);
        assert (settings.get_strv_setting ("ai-providers-enabled").length == 0);
        assert (!settings.is_provider_enabled ("claude"));
        assert (!settings.is_provider_enabled ("codex"));
        assert (settings.ai_claude_path == "");
        assert (settings.ai_codex_path == "");
        assert (settings.ai_default_provider == "claude");
        assert (settings.get_default_model ("claude") == null);
        assert (settings.ai_default_effort == "medium");
        assert (settings.ai_default_sandbox == "default");
        assert (settings.ai_worktree_root == "");
        assert (settings.get_strv_setting ("ai-confirmed-presets").length == 0);
        assert (settings.investigate_follow_renames == true);
        assert (settings.investigate_ignore_ws == false);
        assert (settings.toolbar_show_text == true);
        assert (settings.get_toolbar_layout ("classic").length == 0);
        assert (settings.get_toolbar_layout ("standard-history").length == 0);
        assert (settings.get_toolbar_layout ("standard-local-files").length == 0);

        settings.date_format = "relative";
        settings.time_format = "12h";
        settings.double_click_action = "stage";
        settings.filename_matching = "glob";
        settings.tab_width = 2;
        settings.suppress_confirmation ("agent.first_session");
        assert (settings.is_confirmation_suppressed ("agent.first_session"));
        assert (settings.suppressed_confirmations_count () == 1);
        settings.set_provider_enabled ("claude", true);
        assert (settings.is_provider_enabled ("claude"));
        settings.set_default_model ("claude", "sonnet");
        assert (settings.get_default_model ("claude") == "sonnet");
        settings.mark_preset_confirmed ("commit");
        assert (settings.is_preset_confirmed ("commit"));
        settings.investigate_follow_renames = false;
        settings.investigate_ignore_ws = true;
        settings.toolbar_show_text = false;
        settings.set_toolbar_layout ("standard-history", { "pull", "sep:a" });
        assert ("toolbar-show-text" in changed_keys);
        assert ("toolbar-items-standard-history" in changed_keys);

        var hist_readback = settings2.get_toolbar_layout ("standard-history");
        assert (hist_readback.length == 2);
        assert (hist_readback[0] == "pull");
        assert (hist_readback[1] == "sep:a");
        assert (settings2.toolbar_show_text == false);

        // Empty custom layout sentinel round-trips without reverting to []
        settings.set_toolbar_layout ("classic", { "__empty__" });
        var classic_readback = settings2.get_toolbar_layout ("classic");
        assert (classic_readback.length == 1 && classic_readback[0] == "__empty__");

        assert (settings2.date_format == "relative");
        assert (settings2.tab_width == 2);
        assert (settings2.is_provider_enabled ("claude"));
        assert (settings2.get_default_model ("claude") == "sonnet");
        assert (settings2.is_preset_confirmed ("commit"));

        settings.reset_suppressed_confirmations ();
        assert (settings.suppressed_confirmations_count () == 0);
    }

    private static void test_missing_schema_fallback_subprocess () {
        if (Environment.get_variable ("NOGIT_TEST_MISSING_SCHEMA_CHILD") == "1") {
            var s = new SettingsService ("/nonexistent-schema-dir");
            assert (s.using_fallback);
            assert (s.diff_context_lines == 3);
            assert (s.window_theme == "dark");
            s.diff_context_lines = 12;
            assert (s.diff_context_lines == 12);
            assert (!s.is_provider_enabled ("claude"));
            s.set_provider_enabled ("claude", true);
            assert (s.is_provider_enabled ("claude"));
            s.set_default_model ("claude", "haiku");
            assert (s.get_default_model ("claude") == "haiku");
            s.suppress_confirmation ("p1");
            assert (s.suppressed_confirmations_count () == 1);
            s.reset_suppressed_confirmations ();
            assert (s.suppressed_confirmations_count () == 0);
            return;
        }

        string empty_dir;
        try {
            empty_dir = GLib.DirUtils.make_tmp ("nogit-empty-schema-XXXXXX");
        } catch (GLib.FileError e) {
            error ("make_tmp failed: %s", e.message);
        }
        try {
            string self_bin = Environment.get_variable ("NOGIT_SELF_BIN") ?? "/proc/self/exe";
            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
            );
            launcher.setenv ("GSETTINGS_SCHEMA_DIR", empty_dir, true);
            launcher.setenv ("NOGIT_SCHEMA_DIR", empty_dir, true);
            launcher.setenv ("XDG_DATA_DIRS", empty_dir, true);
            launcher.setenv ("GSETTINGS_BACKEND", "memory", true);
            launcher.setenv ("NOGIT_TEST_MISSING_SCHEMA_CHILD", "1", true);

            var proc = launcher.spawnv ({ self_bin, "-p", "/settings/missing_schema_fallback" });
            string out_s;
            string err_s;
            proc.communicate_utf8 (null, null, out out_s, out err_s);
            if (!proc.get_successful ()) {
                error ("Missing-schema child failed: %s\n%s", out_s, err_s);
            }
        } catch (GLib.Error e) {
            error ("Subprocess test failed: %s", e.message);
        } finally {
            DirUtils.remove (empty_dir);
        }
    }

    /*
     * Review finding 9: the developer's schema (default source) is used before an installed one, so
     * an older installed schema does not shadow it. The "installed" folder is a decoy compiled with
     * a different default.
     */
    private static void test_default_source_before_installed_dir () {
        string decoy;
        try {
            decoy = GLib.DirUtils.make_tmp ("nogit-decoy-schema-XXXXXX");
        } catch (GLib.FileError e) {
            error ("make_tmp failed: %s", e.message);
        }
        string xml = "<schemalist><schema id=\"dev.nogit.NoGit\" path=\"/dev/nogit/NoGit/\">"
            + "<key name=\"tab-width\" type=\"i\"><default>99</default>"
            + "<summary>decoy</summary></key></schema></schemalist>";
        try {
            GLib.FileUtils.set_contents (Path.build_filename (decoy, "dev.nogit.NoGit.gschema.xml"), xml);
            string so;
            string se;
            int status;
            GLib.Process.spawn_sync (null, { "glib-compile-schemas", decoy }, null,
                GLib.SpawnFlags.SEARCH_PATH, null, out so, out se, out status);
            if (status != 0) {
                GLib.Test.skip ("glib-compile-schemas is not available");
                return;
            }
        } catch (GLib.Error e) {
            GLib.Test.skip ("cannot prepare the decoy schema: %s".printf (e.message));
            return;
        }

        string? prev_installed = Environment.get_variable ("NOGIT_INSTALLED_SCHEMA_DIR");
        string? prev_user = Environment.get_variable ("NOGIT_SCHEMA_DIR");
        Environment.set_variable ("NOGIT_INSTALLED_SCHEMA_DIR", decoy, true);
        Environment.unset_variable ("NOGIT_SCHEMA_DIR");
        try {
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            assert (!settings.using_fallback);
            assert (settings.tab_width == 4);   // the build default, not the decoy's 99
        } finally {
            if (prev_installed != null) {
                Environment.set_variable ("NOGIT_INSTALLED_SCHEMA_DIR", prev_installed, true);
            } else {
                Environment.unset_variable ("NOGIT_INSTALLED_SCHEMA_DIR");
            }
            if (prev_user != null) {
                Environment.set_variable ("NOGIT_SCHEMA_DIR", prev_user, true);
            }
            DirUtils.remove (decoy + "/gschemas.compiled");
            DirUtils.remove (decoy + "/dev.nogit.NoGit.gschema.xml");
            DirUtils.remove (decoy);
        }
    }

    /* The main window opened next is the one closed last, else the preferred style; state persists. */
    private static void test_last_main_window () {
        string? schema_dir = Environment.get_variable ("GSETTINGS_SCHEMA_DIR");
        var backend = GLib.SettingsBackend.memory_settings_backend_new ();
        var settings = new SettingsService (schema_dir, backend);
        assert (settings.last_main_window == "");
        assert (!settings.main_window_maximized);
        assert (settings.main_screen_id () == "standard_history");

        settings.main_window_style = MainWindowStyle.WORKING_TREE;
        assert (settings.main_screen_id () == "working_tree_window");

        settings.last_main_window = "log_window";
        settings.main_window_maximized = true;
        settings.main_window_width = 1400;
        settings.main_window_height = 900;
        assert (settings.main_screen_id () == "log_window");

        var settings2 = new SettingsService (schema_dir, backend);
        assert (settings2.main_screen_id () == "log_window");
        assert (settings2.main_window_maximized);
        assert (settings2.main_window_width == 1400);
        assert (settings2.main_window_height == 900);

        settings2.last_main_window = "prefs_window";
        assert (settings2.main_screen_id () == "working_tree_window");
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/settings/defaults_rw_binding", test_defaults_and_read_write_and_binding);
        Test.add_func ("/settings/missing_schema_fallback", test_missing_schema_fallback_subprocess);
        Test.add_func ("/settings/default_source_before_installed_dir", test_default_source_before_installed_dir);
        Test.add_func ("/settings/last_main_window", test_last_main_window);

        return Test.run ();
    }
}
