using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** Row item for a configured git remote in {@link RepoSettingsViewModel}. */
    public class RemoteConfigRow : GLib.Object {
        public string name { get; construct; }
        public string url { get; construct; }

        public RemoteConfigRow (string name, string url) {
            Object (name: name, url: url);
        }
    }

    /**
     * ViewModel for Repository Settings: manages local `user.name` / `user.email` overrides and
     * git remotes (`add`, `rename`, `remove`, `set-url`) backed by {@link RepositorySession}.
     */
    public class RepoSettingsViewModel : RepositoryViewModel {
        public string repo_name { get; private set; default = ""; }
        public string repo_path { get; private set; default = ""; }
        public string dialog_title { get; private set; default = "Repository Settings"; }

        public string user_name { get; set; default = ""; }
        public string user_email { get; set; default = ""; }
        public string effective_identity_hint { get; private set; default = ""; }
        public string? identity_error { get; private set; default = null; }

        public GLib.ListStore remotes { get; private set; }
        public RemoteConfigRow? selected_remote { get; set; default = null; }
        public bool has_selected_remote { get; private set; default = false; }
        public bool remote_form_adding { get; set; default = false; }
        public string remote_name_input { get; set; default = ""; }
        public string remote_url_input { get; set; default = ""; }
        public string? remote_validation_error { get; private set; default = null; }
        public string? remote_error { get; private set; default = null; }
        public bool can_apply_remote { get; private set; default = false; }
        public bool can_remove_remote { get; private set; default = false; }

        private RepositoryOperations? ops = null;
        private string loaded_local_name = "";
        private string loaded_local_email = "";
        private bool identity_dirty = false;
        private bool syncing_identity = false;
        private string? keep_remote_name = null;

        public RepoSettingsViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            remotes = new GLib.ListStore (typeof (RemoteConfigRow));
            var dir = session.info.work_tree ?? session.info.git_dir;
            repo_name = dir.get_basename () ?? "";
            repo_path = Format.display_path (dir.get_path () ?? dir.get_uri ());
            dialog_title = repo_name != "" ? "Repository Settings — %s".printf (repo_name) : "Repository Settings";

            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
                busy = ops.busy;
            }
            notify["user-name"].connect (on_identity_edited);
            notify["user-email"].connect (on_identity_edited);
            notify["selected-remote"].connect (on_selected_remote_changed);
            notify["remote-form-adding"].connect (on_remote_form_mode_changed);
            notify["remote-name-input"].connect (validate_remote_form);
            notify["remote-url-input"].connect (validate_remote_form);

            sync_from_config ();
            if (remotes.get_n_items () == 0) {
                begin_add_remote ();
            }
        }

        public override void dispose_vm () {
            if (ops != null) {
                ops.notify["busy"].disconnect (on_ops_busy_changed);
                ops = null;
            }
            base.dispose_vm ();
        }

        protected override void on_config_changed () {
            sync_from_config ();
        }

        private void on_ops_busy_changed () {
            busy = (ops != null && ops.busy);
            validate_remote_form ();
        }

        private void on_identity_edited () {
            if (!syncing_identity) {
                identity_dirty = true;
                identity_error = null;
            }
        }

        public void select_remote_by_name (string name) {
            for (uint i = 0; i < remotes.get_n_items (); i++) {
                var row = (RemoteConfigRow) remotes.get_item (i);
                if (row.name == name) {
                    selected_remote = row;
                    return;
                }
            }
        }

        public void begin_add_remote () {
            remote_error = null;
            remote_form_adding = true;
            remote_name_input = has_remote ("origin") ? "" : "origin";
            remote_url_input = "";
            validate_remote_form ();
        }

        public void cancel_add_remote () {
            remote_error = null;
            if (remotes.get_n_items () == 0) {
                remote_name_input = "origin";
                remote_url_input = "";
                validate_remote_form ();
                return;
            }
            remote_form_adding = false;
            on_selected_remote_changed ();
        }

        public async bool save_identity () {
            if (ops == null) {
                identity_error = "Repository operations unavailable.";
                return false;
            }
            identity_error = null;
            string next_name = user_name.strip ();
            string next_email = user_email.strip ();

            if (next_name != loaded_local_name) {
                var outcome = yield ops.set_config ("user.name", next_name != "" ? next_name : null);
                if (!outcome.ok) {
                    identity_error = (outcome.error != null) ? outcome.error.message : "Failed to save user.name.";
                    return false;
                }
                loaded_local_name = next_name;
            }
            if (next_email != loaded_local_email) {
                var outcome = yield ops.set_config ("user.email", next_email != "" ? next_email : null);
                if (!outcome.ok) {
                    identity_error = (outcome.error != null) ? outcome.error.message : "Failed to save user.email.";
                    return false;
                }
                loaded_local_email = next_email;
            }
            identity_dirty = false;
            return true;
        }

        public async bool apply_remote_form () {
            string name = remote_name_input.strip ();
            string url = remote_url_input.strip ();
            if (remote_form_adding) {
                bool ok = yield add_remote (name, url);
                if (ok) {
                    remote_form_adding = false;
                    select_remote_by_name (name);
                }
                return ok;
            }
            if (selected_remote == null) {
                return false;
            }
            string cur_name = selected_remote.name;
            string cur_url = selected_remote.url;
            if (name != cur_name) {
                if (!(yield rename_remote (cur_name, name))) {
                    return false;
                }
                cur_name = name;
            }
            if (url != cur_url) {
                if (!(yield set_remote_url (cur_name, url))) {
                    return false;
                }
            }
            select_remote_by_name (cur_name);
            return true;
        }

        public async bool add_remote (string name, string url) {
            if (ops == null) {
                remote_error = "Repository operations unavailable.";
                return false;
            }
            string? err = validate_remote_fields (name, url, null);
            if (err != null) {
                remote_error = err;
                return false;
            }
            remote_error = null;
            keep_remote_name = name;
            var outcome = yield ops.remote_add (name, url);
            if (!outcome.ok) {
                remote_error = (outcome.error != null) ? outcome.error.message : "Failed to add remote.";
                keep_remote_name = null;
                return false;
            }
            select_remote_by_name (name);
            return true;
        }

        public async bool rename_remote (string old_name, string new_name) {
            if (ops == null) {
                remote_error = "Repository operations unavailable.";
                return false;
            }
            string? err = RefNameRules.validate_unique_remote_name (remote_names (), new_name, old_name);
            if (err != null) {
                remote_error = err;
                return false;
            }
            remote_error = null;
            keep_remote_name = new_name;
            var outcome = yield ops.remote_rename (old_name, new_name);
            if (!outcome.ok) {
                remote_error = (outcome.error != null) ? outcome.error.message : "Failed to rename remote.";
                keep_remote_name = null;
                return false;
            }
            select_remote_by_name (new_name);
            return true;
        }

        public async bool set_remote_url (string name, string url) {
            if (ops == null) {
                remote_error = "Repository operations unavailable.";
                return false;
            }
            string? url_err = RefNameRules.validate_remote_url (url);
            if (url_err != null) {
                remote_error = url_err;
                return false;
            }
            remote_error = null;
            keep_remote_name = name;
            var outcome = yield ops.remote_set_url (name, url);
            if (!outcome.ok) {
                remote_error = (outcome.error != null) ? outcome.error.message : "Failed to update remote URL.";
                keep_remote_name = null;
                return false;
            }
            select_remote_by_name (name);
            return true;
        }

        public async bool remove_remote (string name) {
            if (ops == null) {
                remote_error = "Repository operations unavailable.";
                return false;
            }
            remote_error = null;
            var outcome = yield ops.remote_remove (name);
            if (!outcome.ok) {
                remote_error = (outcome.error != null) ? outcome.error.message : "Failed to remove remote.";
                return false;
            }
            if (remotes.get_n_items () == 0) {
                begin_add_remote ();
            }
            return true;
        }

        public async bool remove_selected_remote () {
            if (selected_remote == null) {
                return false;
            }
            return yield remove_remote (selected_remote.name);
        }

        private void sync_from_config () {
            var cfg = session.config;
            string local_name = "";
            string local_email = "";
            string inherited_name = "";
            string inherited_email = "";

            if (cfg != null) {
                foreach (var e in cfg.entries) {
                    string lower_key = e.key.ascii_down ();
                    if (lower_key == "user.name" && e.value != null) {
                        if (e.scope == ConfigScope.LOCAL) {
                            local_name = e.value;
                        } else if (e.scope == ConfigScope.GLOBAL || e.scope == ConfigScope.SYSTEM) {
                            inherited_name = e.value;
                        }
                    } else if (lower_key == "user.email" && e.value != null) {
                        if (e.scope == ConfigScope.LOCAL) {
                            local_email = e.value;
                        } else if (e.scope == ConfigScope.GLOBAL || e.scope == ConfigScope.SYSTEM) {
                            inherited_email = e.value;
                        }
                    }
                }
            }

            loaded_local_name = local_name;
            loaded_local_email = local_email;
            if (!identity_dirty) {
                syncing_identity = true;
                user_name = local_name;
                user_email = local_email;
                syncing_identity = false;
            }

            if (inherited_name != "" || inherited_email != "") {
                effective_identity_hint = "Inherited global/system default: %s <%s>".printf (
                    inherited_name != "" ? inherited_name : "(unset)",
                    inherited_email != "" ? inherited_email : "unset"
                );
            } else {
                effective_identity_hint = "No global/system user.name or user.email set — fill in local overrides below.";
            }

            // Remotes
            string? target_sel = keep_remote_name ?? (selected_remote != null ? selected_remote.name : null);
            keep_remote_name = null;
            var rows = extract_remotes (cfg);
            remotes.splice (0, remotes.get_n_items (), rows.to_array ());

            RemoteConfigRow? restored = null;
            if (target_sel != null) {
                for (uint i = 0; i < remotes.get_n_items (); i++) {
                    var r = (RemoteConfigRow) remotes.get_item (i);
                    if (r.name == target_sel) {
                        restored = r;
                        break;
                    }
                }
            }
            if (restored == null && remotes.get_n_items () > 0) {
                restored = (RemoteConfigRow) remotes.get_item (0);
            }
            selected_remote = restored;
            on_selected_remote_changed ();
        }

        private void on_selected_remote_changed () {
            has_selected_remote = (selected_remote != null);
            if (!remote_form_adding && selected_remote != null) {
                remote_name_input = selected_remote.name;
                remote_url_input = selected_remote.url;
                remote_error = null;
            } else if (!remote_form_adding && selected_remote == null) {
                remote_name_input = "";
                remote_url_input = "";
            }
            validate_remote_form ();
        }

        private void on_remote_form_mode_changed () {
            validate_remote_form ();
        }

        private void validate_remote_form () {
            string n = remote_name_input.strip ();
            string u = remote_url_input.strip ();
            if (!remote_form_adding && selected_remote == null) {
                remote_validation_error = null;
                can_apply_remote = false;
                can_remove_remote = false;
                return;
            }
            string? exclude = (!remote_form_adding && selected_remote != null) ? selected_remote.name : null;
            string? err = (n == "" && u == "" && remote_form_adding)
                ? null
                : validate_remote_fields (n, u, exclude);
            remote_validation_error = err;

            bool valid_now = (n != "" && u != "" && validate_remote_fields (n, u, exclude) == null);
            if (remote_form_adding) {
                can_apply_remote = !busy && valid_now;
            } else if (selected_remote != null) {
                bool changed = (n != selected_remote.name || u != selected_remote.url);
                can_apply_remote = !busy && valid_now && changed;
            } else {
                can_apply_remote = false;
            }
            can_remove_remote = !busy && !remote_form_adding && selected_remote != null;
        }

        /** True when the remote form has edits that have not yet been saved via Apply. */
        public bool has_unsaved_remote_edits () {
            string n = remote_name_input.strip ();
            string u = remote_url_input.strip ();
            if (remote_form_adding) {
                string default_name = has_remote ("origin") ? "" : "origin";
                return u != "" || (n != "" && n != default_name);
            }
            if (selected_remote != null) {
                return n != selected_remote.name || u != selected_remote.url;
            }
            return false;
        }

        private string? validate_remote_fields (string name, string url, string? exclude_name) {
            string? name_err = RefNameRules.validate_unique_remote_name (remote_names (), name, exclude_name);
            if (name_err != null) {
                return name_err;
            }
            return RefNameRules.validate_remote_url (url);
        }

        private bool has_remote (string name) {
            for (uint i = 0; i < remotes.get_n_items (); i++) {
                if (((RemoteConfigRow) remotes.get_item (i)).name == name) {
                    return true;
                }
            }
            return false;
        }

        private Gee.List<string> remote_names () {
            var list = new Gee.ArrayList<string> ();
            for (uint i = 0; i < remotes.get_n_items (); i++) {
                list.add (((RemoteConfigRow) remotes.get_item (i)).name);
            }
            return list;
        }

        private static Gee.ArrayList<GLib.Object> extract_remotes (ConfigSnapshot? cfg) {
            var urls = new Gee.HashMap<string, string> ();
            var names = new Gee.ArrayList<string> ();
            if (cfg != null) {
                foreach (var e in cfg.entries) {
                    if (e.value == null || e.key.length <= 11) {
                        continue;
                    }
                    string lower = e.key.ascii_down ();
                    if (lower.has_prefix ("remote.") && lower.has_suffix (".url")) {
                        string rname = e.key.substring (7, e.key.length - 11);
                        if (rname != "") {
                            if (!urls.has_key (rname)) {
                                names.add (rname);
                            }
                            urls.set (rname, e.value);
                        }
                    }
                }
            }
            names.sort ((a, b) => {
                if (a == "origin" && b != "origin") return -1;
                if (b == "origin" && a != "origin") return 1;
                return strcmp (a, b);
            });
            var rows = new Gee.ArrayList<GLib.Object> ();
            foreach (string name in names) {
                rows.add (new RemoteConfigRow (name, urls.get (name)));
            }
            return rows;
        }
    }
}
