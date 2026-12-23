namespace NoGit.Core {

#if WINDOWS
    [CCode (cname = "_getpid", cheader_filename = "process.h")]
    private extern int platform_getpid ();
#else
    [CCode (cname = "getpid", cheader_filename = "unistd.h")]
    private extern int platform_getpid ();
#endif

    /**
     * Where the installed helper, translations and schemas live, and other small facts that differ
     * between platforms.
     *
     * Unix builds use the absolute folders configured at build time. A Windows install is
     * relocatable (`<root>\bin\nogit.exe`, `<root>\share\...`), so its folders are found from the
     * running executable instead.
     */
    public class InstallPaths : GLib.Object {

        /** File name of the askpass / credential / sequence-editor helper. */
#if WINDOWS
        public const string ASKPASS_NAME = "nogit-askpass.exe";
#else
        public const string ASKPASS_NAME = "nogit-askpass";
#endif

        /** Folder holding the installed `nogit-askpass` helper. */
        public static string helper_dir () {
#if WINDOWS
            return GLib.Path.build_filename (install_root (), "bin");
#else
            return NOGIT_LIBEXECDIR;
#endif
        }

        /** Folder holding the installed `<lang>/LC_MESSAGES/nogit.mo` catalogs. */
        public static string locale_dir () {
#if WINDOWS
            return GLib.Path.build_filename (install_root (), "share", "locale");
#else
            return NOGIT_LOCALEDIR;
#endif
        }

        /** Folder holding the installed, compiled GSettings schema. */
        public static string schema_dir () {
#if WINDOWS
            return GLib.Path.build_filename (install_root (), "share", "glib-2.0", "schemas");
#else
            return SCHEMA_DIR;
#endif
        }

#if WINDOWS
        /*
         * The folder the running executable is in, minus a trailing `bin` or `lib`: the install
         * root of the usual `<root>\bin\nogit.exe` layout.
         */
        private static string install_root () {
            return GLib.Win32.get_package_installation_directory_of_module (null);
        }
#endif

        /** ID of the current process (getpid / _getpid). */
        public static int process_id () {
            return platform_getpid ();
        }
    }
}
