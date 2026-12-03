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
        assert (settings.tab_width == 4);
        assert (settings.max_diff_bytes == 16777216);
        assert (settings.log_order == LogOrder.TOPO);
        assert (settings.show_untracked == UntrackedMode.ALL);
        assert (settings.pull_strategy == PullStrategy.MERGE);
        assert (settings.auto_fetch_minutes == 0);
        assert (settings.confirm_destructive == true);
        assert (settings.reopen_last_repositories == true);
        assert (settings.window_theme == "dark");
        assert (settings.recent_commit_messages.size == 0);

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
        settings.tab_width = 2;
        settings.max_diff_bytes = 32768;
        settings.log_order = LogOrder.DATE;
        settings.show_untracked = UntrackedMode.NORMAL;
        settings.pull_strategy = PullStrategy.REBASE;
        settings.auto_fetch_minutes = 15;
        settings.confirm_destructive = false;
        settings.reopen_last_repositories = false;
        settings.window_theme = "light";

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
        assert (settings2.log_order == LogOrder.DATE);
        assert (settings2.pull_strategy == PullStrategy.REBASE);
        assert (settings2.recent_commit_messages.size == 2);
    }

    private static void test_missing_schema_fallback_subprocess () {
        if (Environment.get_variable ("NOGIT_TEST_MISSING_SCHEMA_CHILD") == "1") {
            var s = new SettingsService ("/nonexistent-schema-dir");
            assert (s.using_fallback);
            assert (s.diff_context_lines == 3);
            assert (s.window_theme == "dark");
            s.diff_context_lines = 12;
            assert (s.diff_context_lines == 12);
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

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/settings/defaults_rw_binding", test_defaults_and_read_write_and_binding);
        Test.add_func ("/settings/missing_schema_fallback", test_missing_schema_fallback_subprocess);

        return Test.run ();
    }
}
