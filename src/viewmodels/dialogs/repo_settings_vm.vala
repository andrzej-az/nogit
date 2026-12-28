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

    public class LfsPatternRow : GLib.Object {
        public string pattern { get; construct; }
        public string rule { get; construct; }

        public LfsPatternRow (string pattern, string rule) {
            Object (pattern: pattern, rule: rule);
        }
    }

    public class SubmoduleConfigRow : GLib.Object {
        public string name { get; construct; }
        public string path { get; construct; }
        public string url { get; set; }
        public string active_url { get; set; }
        public string branch { get; set; }
        public string state_label { get; set; }
        public bool url_out_of_sync { get { return active_url != "" && url != "" && active_url != url; } }
        public bool has_embedded_git_dir { get; construct; default = false; }

        public SubmoduleConfigRow (
            string name,
            string path,
            string url,
            string active_url,
            string branch,
            string state_label,
            bool has_embedded_git_dir
        ) {
            Object (
                name: name,
                path: path,
                url: url,
                active_url: active_url,
                branch: branch,
                state_label: state_label,
                has_embedded_git_dir: has_embedded_git_dir
            );
        }
    }

    /**
     * ViewModel for Repository Settings: manages local `user.name` / `user.email` overrides,
     * the local `core.sshCommand`, credential.helper, `nogit.tagGroup.*` tag grouping, read-only Git LFS inspection,
     * and git remotes (`add`, `rename`, `remove`, `set-url`) backed by {@link RepositorySession}.
     */
    public class RepoSettingsViewModel : RepositoryViewModel {
        public string repo_name { get; private set; default = ""; }
        public string repo_path { get; private set; default = ""; }
        public string dialog_title { get; private set; default = ""; }

        public string user_name { get; set; default = ""; }
        public string user_email { get; set; default = ""; }
        public string effective_identity_hint { get; private set; default = ""; }
        public string? identity_error { get; private set; default = null; }

        // SSH command (Git Config tab): the repository's own core.sshCommand
        public string ssh_command { get; set; default = ""; }
        public string effective_ssh_hint { get; private set; default = ""; }
        public string? ssh_command_error { get; private set; default = null; }
        private string loaded_ssh_command = "";
        private bool ssh_dirty = false;
        private bool syncing_ssh = false;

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

        // Credential Helper tab
        public int credential_helper_mode { get; set; default = 0; }
        public string credential_chain_text { get; private set; default = ""; }
        private int loaded_cred_mode = 0;

        // Tag-Grouping tab
        public bool tag_group_enabled { get; set; default = false; }
        public string tag_release_pattern { get; set; default = "v*"; }
        public string tag_milestone_pattern { get; set; default = "milestone-*"; }
        public string tag_fallback { get; set; default = "other"; }
        public string tag_preview_text { get; private set; default = ""; }
        private bool tag_dirty = false;
        private bool syncing_tags = false;

        // Worktrees tab: the files new worktrees copy (D3), one pattern a line, and their color
        public string worktree_copy_files { get; set; default = ""; }
        /** 0 = Auto (an unused palette color), else {@link WorktreeColors.PALETTE}[index - 1]. */
        public uint worktree_default_color_index { get; set; default = 0; }
        private bool worktree_dirty = false;
        private bool syncing_worktree = false;

        // Git LFS (read-only)
        public string lfs_status_text { get; private set; default = ""; }
        public GLib.ListStore lfs_patterns { get; private set; }

        // Submodules
        public GLib.ListStore submodules { get; private set; }
        public string? submodule_message { get; private set; default = null; }

        // Performance (commit-graph, maintenance, untracked cache, fsmonitor)
        public bool has_commit_graph { get; private set; default = false; }
        public bool maintenance_enabled { get; private set; default = false; }
        public bool untracked_cache_enabled { get; private set; default = false; }
        public bool fsmonitor_enabled { get; private set; default = false; }
        public string commit_graph_status_text { get; private set; default = ""; }
        public string untracked_cache_status_text { get; private set; default = ""; }
        public string? performance_message { get; private set; default = null; }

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
            lfs_status_text = _("Checking git-lfs...");
            remotes = new GLib.ListStore (typeof (RemoteConfigRow));
            lfs_patterns = new GLib.ListStore (typeof (LfsPatternRow));
            submodules = new GLib.ListStore (typeof (SubmoduleConfigRow));
            var dir = session.info.work_tree ?? session.info.git_dir;
            repo_name = dir.get_basename () ?? "";
            repo_path = Format.display_path (dir.get_path () ?? dir.get_uri ());
            dialog_title = repo_name != "" ? _("Repository Settings — %s").printf (repo_name) : _("Repository Settings");

            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
                busy = ops.busy;
            }
            notify["user-name"].connect (on_identity_edited);
            notify["user-email"].connect (on_identity_edited);
            notify["ssh-command"].connect (on_ssh_command_edited);
            notify["selected-remote"].connect (on_selected_remote_changed);
            notify["remote-form-adding"].connect (on_remote_form_mode_changed);
            notify["remote-name-input"].connect (validate_remote_form);
            notify["remote-url-input"].connect (validate_remote_form);
            notify["tag-group-enabled"].connect (on_tag_setting_edited);
            notify["worktree-copy-files"].connect (on_worktree_setting_edited);
            notify["worktree-default-color-index"].connect (on_worktree_setting_edited);
            notify["tag-release-pattern"].connect (on_tag_setting_edited);
            notify["tag-milestone-pattern"].connect (on_tag_setting_edited);
            notify["tag-fallback"].connect (on_tag_setting_edited);

            sync_from_config ();
            refresh_performance_state ();
            if (remotes.get_n_items () == 0) {
                begin_add_remote ();
            }
            update_tag_preview ();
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

        private void on_ssh_command_edited () {
            if (!syncing_ssh) {
                ssh_dirty = true;
                ssh_command_error = null;
            }
        }

        private void on_worktree_setting_edited () {
            if (!syncing_worktree) {
                worktree_dirty = true;
            }
        }

        /** The copy-files patterns as typed: one a line, blank lines and spaces around dropped. */
        public string[] worktree_copy_patterns () {
            var list = new Gee.ArrayList<string> ();
            foreach (unowned string line in worktree_copy_files.split ("\n")) {
                string p = line.strip ();
                if (p != "" && !list.contains (p)) {
                    list.add (p);
                }
            }
            return list.to_array ();
        }

        private void on_tag_setting_edited () {
            if (!syncing_tags) {
                tag_dirty = true;
            }
            update_tag_preview ();
        }

        private void update_tag_preview () {
            var tag_rows = new GLib.ListStore (typeof (BranchRow));
            if (session.refs != null) {
                foreach (var r in session.refs) {
                    if (r.kind == RefKind.TAG) {
                        tag_rows.append (new BranchRow (r, 0, 0));
                    }
                }
            }
            uint total = tag_rows.get_n_items ();
            if (!tag_group_enabled) {
                /* TRANSLATORS: %u is the number of repository tags. */
                tag_preview_text = ngettext ("Preview: disabled (%u tag shown flat)", "Preview: disabled (%u tags shown flat)", total).printf (total);
                return;
            }
            var groups = BranchesPanelViewModel.compute_tag_groups (
                tag_rows, tag_release_pattern, tag_milestone_pattern, tag_fallback
            );
            tag_preview_text = _("Preview: %u tag%s into %d group%s").printf (
                total, total == 1 ? "" : "s", groups.size, groups.size == 1 ? "" : "s"
            );
        }

        public async void load_lfs_info_async (GLib.Cancellable? c = null) {
            var patterns = new Gee.ArrayList<LfsPatternRow> ();
            var root = session.info.work_tree;
            if (root != null) {
                string? root_p = root.get_path ();
                if (root_p != null) {
                    string attr_path = GLib.Path.build_filename (root_p, ".gitattributes");
                    if (GLib.FileUtils.test (attr_path, GLib.FileTest.IS_REGULAR)) {
                        try {
                            string raw;
                            GLib.FileUtils.get_contents (attr_path, out raw);
                            foreach (string line in raw.split ("\n")) {
                                string t = line.strip ();
                                if (t != "" && !t.has_prefix ("#") && t.contains ("filter=lfs")) {
                                    string[] tok = t.split_set (" \t", 2);
                                    patterns.add (new LfsPatternRow (tok[0], t));
                                }
                            }
                        } catch (GLib.Error e) {
                        }
                    }
                }
            }
            lfs_patterns.splice (0, lfs_patterns.get_n_items (), patterns.to_array ());

            try {
                var launcher = new GLib.SubprocessLauncher (
                    GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
                );
                var launch = GitLaunch.resolve ("git");
                launch.apply (launcher);
                var p = launcher.spawnv ({ launch.exe, "lfs", "version" });
                string? out_s = null;
                string? err_s = null;
                yield p.communicate_utf8_async (null, c, out out_s, out err_s);
                if (p.get_successful ()) {
                    lfs_status_text = _("%s · %d tracked LFS rule%s in .gitattributes").printf (
                        (out_s ?? "git-lfs installed").strip (),
                        patterns.size,
                        patterns.size == 1 ? "" : "s"
                    );
                } else {
                    lfs_status_text = _("git-lfs binary not available · %d tracked rule%s in .gitattributes").printf (
                        patterns.size, patterns.size == 1 ? "" : "s"
                    );
                }
            } catch (GLib.Error e) {
                lfs_status_text = _("git-lfs unavailable (%s)").printf (e.message);
            }
        }

        public async bool save_all_async () {
            if (!(yield save_identity ())) {
                return false;
            }
            if (!(yield save_ssh_command ())) {
                return false;
            }
            if (ops == null) {
                return true;
            }
            if (credential_helper_mode != loaded_cred_mode) {
                if (credential_helper_mode == 0) {
                    yield ops.set_config ("credential.helper", null);
                } else if (credential_helper_mode == 1) {
                    if (session.credentials != null && session.git_operations != null) {
                        try {
                            yield session.credentials.configure_local_credential_helper (
                                session.git_operations, session.info
                            );
                        } catch (GLib.Error e) {
                            identity_error = e.message;
                            return false;
                        }
                    }
                } else {
                    yield ops.set_config ("credential.helper", "");
                }
                loaded_cred_mode = credential_helper_mode;
            }
            if (tag_dirty) {
                yield ops.set_config ("nogit.tagGroup.enabled", tag_group_enabled ? "true" : "false");
                yield ops.set_config ("nogit.tagGroup.release", tag_release_pattern.strip ());
                yield ops.set_config ("nogit.tagGroup.milestone", tag_milestone_pattern.strip ());
                yield ops.set_config ("nogit.tagGroup.fallback", tag_fallback.strip ());
                tag_dirty = false;
            }
            if (worktree_dirty) {
                var o = yield ops.set_config_values (WorktreeService.COPY_FILES_KEY, worktree_copy_patterns ());
                if (!o.ok) {
                    return false;
                }
                uint ci = worktree_default_color_index;
                string? color = ci >= 1 && ci <= WorktreeColors.PALETTE.length ? WorktreeColors.PALETTE[ci - 1] : null;
                o = yield ops.set_config (WorktreeService.DEFAULT_COLOR_KEY, color);
                if (!o.ok) {
                    return false;
                }
                worktree_dirty = false;
            }
            return true;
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

        /** Writes `core.sshCommand` to .git/config; an empty field removes the repository's own value. */
        public async bool save_ssh_command () {
            if (ops == null) {
                ssh_command_error = "Repository operations unavailable.";
                return false;
            }
            ssh_command_error = null;
            string next = ssh_command.strip ();
            if (next != loaded_ssh_command) {
                var outcome = yield ops.set_config ("core.sshCommand", next != "" ? next : null);
                if (!outcome.ok) {
                    ssh_command_error = (outcome.error != null) ? outcome.error.message : "Failed to save core.sshCommand.";
                    return false;
                }
                loaded_ssh_command = next;
            }
            // The config refresh the save triggers arrives while the field is still dirty, so show
            // the saved (trimmed) value here.
            syncing_ssh = true;
            ssh_command = next;
            syncing_ssh = false;
            ssh_dirty = false;
            return true;
        }

        /**
         * The hint under the SSH command field: what git uses when the field is empty, and a
         * warning when GIT_SSH_COMMAND (which git prefers over core.sshCommand) is set.
         */
        public static string ssh_hint_text (string inherited, string? env_command) {
            string hint = inherited != ""
                ? _("Inherited global/system default: %s").printf (inherited)
                : _("Leave empty to run ssh, which reads ~/.ssh/config.");
            if (env_command != null && env_command.strip () != "") {
                hint += "\n" + _("GIT_SSH_COMMAND is set in NoGit's environment and takes precedence over this setting.");
            }
            return hint;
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

        private void sync_from_config () {
            var cfg = session.config;
            string local_name = "";
            string local_email = "";
            string inherited_name = "";
            string inherited_email = "";
            string local_ssh = "";
            string inherited_ssh = "";

            if (cfg != null) {
                foreach (var e in cfg.entries) {
                    string lower_key = e.key.ascii_down ();
                    if (lower_key == "core.sshcommand" && e.value != null) {
                        if (e.scope == ConfigScope.LOCAL) {
                            local_ssh = e.value;
                        } else if (e.scope == ConfigScope.GLOBAL || e.scope == ConfigScope.SYSTEM) {
                            inherited_ssh = e.value;
                        }
                    } else if (lower_key == "user.name" && e.value != null) {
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
                effective_identity_hint = _("Inherited global/system default: %s <%s>").printf (
                    inherited_name != "" ? inherited_name : _("(unset)"),
                    inherited_email != "" ? inherited_email : _("unset")
                );
            } else {
                effective_identity_hint = _("No global/system user.name or user.email set — fill in local overrides below.");
            }

            loaded_ssh_command = local_ssh;
            if (!ssh_dirty) {
                syncing_ssh = true;
                ssh_command = local_ssh;
                syncing_ssh = false;
            }
            effective_ssh_hint = ssh_hint_text (inherited_ssh, GLib.Environment.get_variable ("GIT_SSH_COMMAND"));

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

            // Credential helper chain & local mode
            var chain = new Gee.ArrayList<string> ();
            string? local_helper = null;
            if (cfg != null) {
                foreach (var e in cfg.entries) {
                    if (e.key.ascii_down () == "credential.helper") {
                        string val = e.value ?? "";
                        string scope_lbl = e.scope.to_string ().down ();
                        string src = (e.origin != "") ? e.origin : scope_lbl;
                        chain.add ("%s: %s".printf (src, val == "" ? _("(reset/disabled)") : val));
                        if (e.scope == ConfigScope.LOCAL) {
                            local_helper = val;
                        }
                    }
                }
            }
            if (local_helper == null) {
                loaded_cred_mode = 0;
            } else if (local_helper == "") {
                loaded_cred_mode = 2;
            } else if (local_helper.contains ("nogit") || local_helper.contains ("credential")) {
                loaded_cred_mode = 1;
            } else {
                loaded_cred_mode = 0;
            }
            credential_helper_mode = loaded_cred_mode;
            credential_chain_text = chain.size > 0
                ? string.joinv ("\n", chain.to_array ())
                : _("(No credential.helper configured at any scope)");

            // Tag-Grouping config
            if (!tag_dirty && cfg != null) {
                syncing_tags = true;
                string? en = cfg.get_string ("nogit.tagGroup.enabled");
                tag_group_enabled = (en != null && (en.down () == "true" || en == "1"));
                string? rp = cfg.get_string ("nogit.tagGroup.release");
                if (rp != null) tag_release_pattern = rp;
                string? mp = cfg.get_string ("nogit.tagGroup.milestone");
                if (mp != null) tag_milestone_pattern = mp;
                string? fb = cfg.get_string ("nogit.tagGroup.fallback");
                if (fb != null) tag_fallback = fb;
                syncing_tags = false;
            }
            update_tag_preview ();

            if (!worktree_dirty && cfg != null) {
                syncing_worktree = true;
                worktree_copy_files = string.joinv ("\n", cfg.get_all (WorktreeService.COPY_FILES_KEY).to_array ());
                string? dc = cfg.get_string (WorktreeService.DEFAULT_COLOR_KEY);
                uint idx = 0;
                for (int i = 0; dc != null && i < WorktreeColors.PALETTE.length; i++) {
                    if (WorktreeColors.PALETTE[i] == dc.strip ()) {
                        idx = i + 1;
                    }
                }
                worktree_default_color_index = idx;
                syncing_worktree = false;
            }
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

        public void refresh_performance_state () {
            has_commit_graph = session.info.has_commit_graph;
            commit_graph_status_text = has_commit_graph
                ? _("Commit-graph index is present (objects/info/commit-graph).")
                : _("No commit-graph index found. Writing one speeds up history loading on large repositories.");
            bool maint = false;
            bool uc = false;
            bool fsm = false;
            if (session.config != null) {
                foreach (var e in session.config.entries) {
                    string val = (e.value ?? "").down ();
                    if (e.key == "maintenance.auto" && val != "" && val != "false" && val != "0") {
                        maint = true;
                    } else if (e.key == "maintenance.strategy" && val != "") {
                        maint = true;
                    } else if (e.key == "core.untrackedcache") {
                        uc = (val == "true" || val == "1" || val == "yes");
                    } else if (e.key == "core.fsmonitor") {
                        fsm = (val == "true" || val == "1" || val == "yes");
                    }
                }
            }
            maintenance_enabled = maint;
            untracked_cache_enabled = uc;
            fsmonitor_enabled = fsm;
            untracked_cache_status_text = uc
                ? _("Untracked cache is enabled (core.untrackedCache = true).")
                : _("Untracked cache is off. Speeds up git status in repositories with many directories.");
        }

        public async bool set_untracked_cache_async (bool enabled) {
            if (ops == null) {
                return false;
            }
            performance_message = null;
            if (enabled) {
                bool ok_test = yield ops.test_untracked_cache ();
                if (!ok_test) {
                    untracked_cache_enabled = false;
                    performance_message = _("This filesystem does not reliably preserve directory mtimes for core.untrackedCache.");
                    return false;
                }
            }
            var outcome = yield ops.set_config ("core.untrackedCache", enabled ? "true" : "false");
            if (!outcome.ok) {
                performance_message = outcome.error != null ? outcome.error.message : _("Failed to update core.untrackedCache.");
                return false;
            }
            untracked_cache_enabled = enabled;
            untracked_cache_status_text = enabled
                ? _("Untracked cache is enabled (core.untrackedCache = true).")
                : _("Untracked cache is off. Speeds up git status in repositories with many directories.");
            performance_message = enabled ? _("Untracked cache enabled.") : _("Untracked cache disabled.");
            return true;
        }

        public async bool set_fsmonitor_async (bool enabled) {
            if (ops == null) {
                return false;
            }
            performance_message = null;
            var outcome = yield ops.set_config ("core.fsmonitor", enabled ? "true" : "false");
            if (!outcome.ok) {
                performance_message = outcome.error != null ? outcome.error.message : _("Failed to update core.fsmonitor.");
                return false;
            }
            fsmonitor_enabled = enabled;
            performance_message = enabled ? _("Built-in filesystem monitor enabled (core.fsmonitor).") : _("Filesystem monitor disabled.");
            return true;
        }

        public async bool write_commit_graph_async () {
            if (ops == null) {
                return false;
            }
            performance_message = null;
            var outcome = yield ops.write_commit_graph ();
            if (!outcome.ok) {
                performance_message = outcome.error != null ? outcome.error.message : _("Failed to write commit-graph.");
                return false;
            }
            session.info.has_commit_graph = true;
            refresh_performance_state ();
            performance_message = _("Commit-graph written.");
            return true;
        }

        public async bool start_maintenance_async () {
            if (ops == null) {
                return false;
            }
            performance_message = null;
            var outcome = yield ops.start_maintenance ();
            if (!outcome.ok) {
                performance_message = outcome.error != null ? outcome.error.message : "Failed to enable git maintenance.";
                return false;
            }
            maintenance_enabled = true;
            performance_message = _("Background git maintenance started.");
            return true;
        }

        public async void load_submodules_async () {
            try {
                var list = yield session.backend.submodules (session.info, null);
                var flat = new Gee.ArrayList<SubmoduleInfo> ();
                foreach (var sm in list) {
                    sm.collect_recursive (flat);
                }
                var rows = new Gee.ArrayList<GLib.Object> ();
                foreach (var sm in flat) {
                    rows.add (new SubmoduleConfigRow (
                        sm.name,
                        sm.path,
                        sm.url,
                        sm.active_url,
                        sm.branch ?? "",
                        localized_state_label (sm),
                        sm.has_embedded_git_dir
                    ));
                }
                submodules.splice (0, submodules.get_n_items (), rows.to_array ());
            } catch (GLib.Error e) {
                submodule_message = e.message;
            }
        }

        private static string localized_state_label (SubmoduleInfo sm) {
            switch (sm.state) {
                case SubmoduleState.MISSING:
                    return _("Missing");
                case SubmoduleState.UNINITIALIZED:
                    return _("Not initialised");
                case SubmoduleState.OUT_OF_DATE:
                    return _("Out of date");
                case SubmoduleState.MODIFIED:
                    return _("Modified");
                case SubmoduleState.CONFLICT:
                    return _("Conflict");
                case SubmoduleState.SPARSE_EXCLUDED:
                    return _("Sparse-excluded");
                case SubmoduleState.SYNCED:
                default:
                    return sm.has_embedded_git_dir ? _("Embedded .git") : _("In sync");
            }
        }

        public async bool submodule_sync_async (string? path = null) {
            if (ops == null) return false;
            submodule_message = null;
            var outcome = yield ops.submodule_sync (path);
            if (!outcome.ok) {
                submodule_message = outcome.error != null ? outcome.error.message : "Submodule sync failed.";
                return false;
            }
            yield load_submodules_async ();
            submodule_message = _("Synced submodule URLs.");
            return true;
        }

        public async bool submodule_set_url_async (string path, string url) {
            if (ops == null) return false;
            submodule_message = null;
            var outcome = yield ops.submodule_set_url (path, url);
            if (!outcome.ok) {
                submodule_message = outcome.error != null ? outcome.error.message : "Failed to update submodule URL.";
                return false;
            }
            yield load_submodules_async ();
            submodule_message = _("Updated submodule URL for %s.").printf (path);
            return true;
        }

        public async bool submodule_set_branch_async (string path, string? branch) {
            if (ops == null) return false;
            submodule_message = null;
            var outcome = yield ops.submodule_set_branch (path, branch);
            if (!outcome.ok) {
                submodule_message = outcome.error != null ? outcome.error.message : _("Failed to set submodule branch.");
                return false;
            }
            yield load_submodules_async ();
            submodule_message = (branch != null && branch.strip () != "")
                ? _("Set branch '%s' for %s.").printf (branch.strip (), path)
                : _("Cleared branch tracking for %s (tracks recorded commit).").printf (path);
            return true;
        }

        public async bool submodule_absorb_async (string? path = null) {
            if (ops == null) return false;
            submodule_message = null;
            var outcome = yield ops.submodule_absorbgitdirs (path);
            if (!outcome.ok) {
                submodule_message = outcome.error != null ? outcome.error.message : "Absorb git dirs failed.";
                return false;
            }
            yield load_submodules_async ();
            submodule_message = _("Absorbed submodule .git directory.");
            return true;
        }
    }
}
