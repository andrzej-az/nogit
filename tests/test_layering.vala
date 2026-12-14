namespace NoGitTests {

    private static string run_tool (string[] argv) {
        try {
            var proc = new GLib.Subprocess.newv (
                argv,
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
            );
            string stdout_buf;
            string stderr_buf;
            proc.communicate_utf8 (null, null, out stdout_buf, out stderr_buf);
            if (!proc.get_successful ()) {
                error ("Command %s failed: %s", argv[0], stderr_buf);
            }
            return stdout_buf;
        } catch (GLib.Error e) {
            error ("Failed to run %s: %s", argv[0], e.message);
        }
    }

    private static void test_no_gtk_in_headless_binaries () {
        string? bins_env = Environment.get_variable ("NOGIT_HEADLESS_BINS");
        assert (bins_env != null && bins_env.length > 0);
        string[] bins = bins_env.split (":");
        assert (bins.length >= 6);

        foreach (unowned string bin in bins) {
            assert (FileUtils.test (bin, FileTest.IS_EXECUTABLE));
            string ldd_out = run_tool ({ "ldd", bin });
            if ("libgtk-4" in ldd_out || "libgtk-3" in ldd_out) {
                error ("Headless binary '%s' unexpectedly links GTK:\n%s", bin, ldd_out);
            }
        }
    }

    private static void test_no_gtk_symbols_in_layer_libs () {
        string? libs_env = Environment.get_variable ("NOGIT_HEADLESS_LIBS");
        assert (libs_env != null && libs_env.length > 0);
        string[] libs = libs_env.split (":");
        assert (libs.length >= 5);

        foreach (unowned string lib in libs) {
            assert (FileUtils.test (lib, FileTest.IS_REGULAR));
            string nm_out = run_tool ({ "nm", "-u", lib });
            foreach (unowned string line in nm_out.split ("\n")) {
                string trimmed = line.strip ();
                if (trimmed.has_prefix ("U ")) {
                    string sym = trimmed.substring (2).strip ();
                    if (sym.has_prefix ("gtk_") || sym.has_prefix ("gdk_") || sym.has_prefix ("gsk_")) {
                        error ("Non-GTK layer library '%s' references GTK/GDK/GSK symbol '%s'", lib, sym);
                    }
                }
            }
        }
    }

    private static void test_no_fixtures_symbols_in_ui_or_viewmodels () {
        string? libs_env = Environment.get_variable ("NOGIT_NO_FIXTURES_LIBS");
        assert (libs_env != null && libs_env.length > 0);
        string[] libs = libs_env.split (":");
        assert (libs.length == 2);

        foreach (unowned string lib in libs) {
            assert (FileUtils.test (lib, FileTest.IS_REGULAR));
            string nm_out = run_tool ({ "nm", "-u", lib });
            foreach (unowned string line in nm_out.split ("\n")) {
                string trimmed = line.strip ();
                if (trimmed.has_prefix ("U ")) {
                    string sym = trimmed.substring (2).strip ();
                    if (sym.has_prefix ("no_git_fixtures_")) {
                        error ("Layer library '%s' unexpectedly references fixtures symbol '%s'", lib, sym);
                    }
                }
            }
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/layering/no_gtk_in_headless_binaries", test_no_gtk_in_headless_binaries);
        Test.add_func ("/layering/no_gtk_symbols_in_layer_libs", test_no_gtk_symbols_in_layer_libs);
        Test.add_func ("/layering/no_fixtures_symbols_in_ui_or_viewmodels", test_no_fixtures_symbols_in_ui_or_viewmodels);

        return Test.run ();
    }
}
