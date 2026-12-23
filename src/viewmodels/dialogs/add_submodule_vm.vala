using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * ViewModel for the Add Submodule dialog (`dialog_add_submodule` in `dialogs_workflow.ui`).
     */
    public class AddSubmoduleViewModel : RepositoryViewModel {
        public string url { get; set; default = ""; }
        public string sub_path { get; set; default = ""; }
        public string branch { get; set; default = ""; }
        public bool path_edited_by_user { get; set; default = false; }

        public string? validation_error { get; private set; default = null; }
        public string? submit_error { get; private set; default = null; }
        public bool can_add { get; private set; default = false; }

        private RepositoryOperations? ops = null;
        private bool updating_suggested_path = false;
        private string? ignored_path_checked = null;
        private bool path_is_ignored = false;
        private uint ignore_seq = 0;

        public AddSubmoduleViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
                busy = ops.busy;
            }
            notify["url"].connect (on_url_changed);
            notify["sub-path"].connect (on_sub_path_changed);
            notify["branch"].connect (revalidate);
            revalidate ();
        }

        public override void dispose_vm () {
            if (ops != null) {
                ops.notify["busy"].disconnect (on_ops_busy_changed);
                ops = null;
            }
            base.dispose_vm ();
        }

        private void on_ops_busy_changed () {
            busy = (ops != null && ops.busy);
            revalidate ();
        }

        private void on_url_changed () {
            submit_error = null;
            if (!path_edited_by_user) {
                updating_suggested_path = true;
                sub_path = suggest_path_for_url (url);
                updating_suggested_path = false;
            }
            revalidate ();
            refresh_ignore_check.begin ();
        }

        private void on_sub_path_changed () {
            submit_error = null;
            if (!updating_suggested_path) {
                path_edited_by_user = true;
            }
            revalidate ();
            refresh_ignore_check.begin ();
        }

        public static string suggest_path_for_url (string raw_url) {
            string u = raw_url.strip ();
            while (u.has_suffix ("/") || (PathUtil.WINDOWS_PATHS && u.has_suffix ("\\"))) {
                u = u.substring (0, u.length - 1);
            }
            if (u == "") {
                return "";
            }
            int slash = u.last_index_of ("/");
            if (PathUtil.WINDOWS_PATHS) {
                slash = int.max (slash, u.last_index_of ("\\"));
            }
            int colon = u.last_index_of (":");
            int sep = int.max (slash, colon);
            string base_name = (sep >= 0 && sep + 1 < u.length) ? u.substring (sep + 1) : u;
            if (base_name.has_suffix (".git") && base_name.length > 4) {
                base_name = base_name.substring (0, base_name.length - 4);
            }
            return base_name.strip ();
        }

        public void revalidate () {
            string? err = validate ();
            validation_error = err;
            can_add = !busy && err == null && url.strip () != "" && sub_path.strip () != "";
        }

        public string? validate () {
            string u = url.strip ();
            string p = sub_path.strip ();
            string b = branch.strip ();
            if (u == "" && p == "") {
                return null;
            }
            if (u == "") {
                return _("Enter a submodule repository URL.");
            }
            if (u.has_prefix ("-")) {
                return _("URL cannot start with '-'.");
            }
            if (p == "") {
                return _("Enter a destination path inside this repository.");
            }
            if (GLib.Path.is_absolute (p) || p.has_prefix ("-") || p == "." || p == "..") {
                return _("Path must be a clean relative path inside the repository.");
            }
            // git accepts either separator on Windows, so ".." is looked for after both.
            string segs = PathUtil.WINDOWS_PATHS ? p.replace ("\\", "/") : p;
            foreach (string seg in segs.split ("/")) {
                if (seg == "..") {
                    return _("Path cannot contain '..'.");
                }
            }
            if (b != "" && b.has_prefix ("-")) {
                return _("Branch name cannot start with '-'.");
            }
            if (session.submodules != null) {
                foreach (var sm in session.submodules) {
                    if (sm.path == p) {
                        return _("A submodule already exists at '%s'.").printf (p);
                    }
                }
            }
            if (path_is_ignored && ignored_path_checked == p) {
                return _("Path '%s' is matched by .gitignore.").printf (p);
            }
            return null;
        }

        private async void refresh_ignore_check () {
            string p = sub_path.strip ();
            uint seq = ++ignore_seq;
            if (p == "" || GLib.Path.is_absolute (p) || p.has_prefix ("-")) {
                ignored_path_checked = p;
                path_is_ignored = false;
                revalidate ();
                return;
            }
            bool ignored = false;
            try {
                ignored = yield session.backend.is_path_ignored (session.info, p);
            } catch (GLib.Error e) {
                ignored = false;
            }
            if (seq != ignore_seq || session.closed) {
                return;
            }
            ignored_path_checked = p;
            path_is_ignored = ignored;
            revalidate ();
        }

        public async bool add_async () {
            if (ops == null) {
                submit_error = _("Repository operations are unavailable.");
                return false;
            }
            string p_check = sub_path.strip ();
            if (p_check != "" && ignored_path_checked != p_check) {
                yield refresh_ignore_check ();
            }
            revalidate ();
            if (!can_add) {
                submit_error = validation_error;
                return false;
            }
            submit_error = null;
            string? br = branch.strip () != "" ? branch.strip () : null;
            var outcome = yield ops.submodule_add (url.strip (), sub_path.strip (), br);
            if (!outcome.ok) {
                submit_error = outcome.error != null ? outcome.error.message : _("Failed to add submodule.");
                return false;
            }
            return true;
        }
    }
}
