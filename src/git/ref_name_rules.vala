using NoGit.Core;

namespace NoGit.Git {

    /**
     * Local git ref-name validation (`git check-ref-format` rules) and branch-prefix suggestions
     * computed from existing repository refs.
     */
    public class RefNameRules : GLib.Object {
        private const string[] DEFAULT_PREFIXES = {
            "feature/", "bugfix/", "hotfix/", "release/"
        };

        /**
         * Validates `raw` against git branch naming rules. Returns `null` when valid, or a
         * user-facing explanation when invalid.
         */
        public static string? validate_branch_name (string? raw) {
            return validate_name (raw, "Branch", true);
        }

        /**
         * Validates `raw` against git tag naming rules. Returns `null` when valid, or a
         * user-facing explanation when invalid.
         */
        public static string? validate_tag_name (string? raw) {
            return validate_name (raw, "Tag", false);
        }

        /**
         * Validates `raw` against git remote naming rules. Returns `null` when valid, or a
         * user-facing explanation when invalid.
         */
        public static string? validate_remote_name (string? raw) {
            return validate_name (raw, "Remote", false);
        }

        /**
         * Validates `raw` as a new/renamed remote name against `existing_names` (ignoring
         * `exclude_name` when renaming). Returns `null` when valid, else an error message.
         */
        public static string? validate_unique_remote_name (
            Gee.Collection<string>? existing_names,
            string? raw,
            string? exclude_name = null
        ) {
            string? fmt_err = validate_remote_name (raw);
            if (fmt_err != null) {
                return fmt_err;
            }
            if (existing_names != null) {
                foreach (string existing in existing_names) {
                    if (exclude_name != null && existing == exclude_name) {
                        continue;
                    }
                    if (existing == raw) {
                        return "Remote '%s' already exists.".printf (raw);
                    }
                }
            }
            return null;
        }

        /**
         * Syntactic validation of a git remote URL (scheme://..., [user@]host:path, or local path).
         * Returns `null` when syntactically valid, else a user-facing explanation.
         */
        public static string? validate_remote_url (string? raw) {
            if (raw == null || raw.strip ().length == 0) {
                return "Remote URL cannot be empty.";
            }
            string url = raw.strip ();
            if (url.has_prefix ("-")) {
                return "Remote URL cannot start with '-'.";
            }
            for (int i = 0; i < url.length; i++) {
                uint8 ch = (uint8) url[i];
                if (ch < 0x20 || ch == 0x7f) {
                    return "Remote URL cannot contain control characters.";
                }
            }
            int scheme_sep = url.index_of ("://");
            if (scheme_sep >= 0) {
                string scheme = url.substring (0, scheme_sep);
                string rest = url.substring (scheme_sep + 3);
                if (!is_valid_url_scheme (scheme) || rest.length == 0) {
                    return "Enter a valid URL after '%s://'.".printf (scheme);
                }
                if (scheme.ascii_down () == "file") {
                    return null;
                }
                if (" " in rest || "\t" in rest) {
                    return "Remote URL cannot contain spaces.";
                }
                int slash = rest.index_of_char ('/');
                string authority = (slash >= 0) ? rest.substring (0, slash) : rest;
                if (authority.length == 0 || authority.has_prefix ("@") || authority.has_suffix ("@")) {
                    return "Remote URL must specify a host.";
                }
                return null;
            }
            if (PathUtil.WINDOWS_PATHS && PathUtil.is_windows_style_local_path (url)) {
                // C:\repo, C:/repo, \\server\share\repo, \repo, .\repo: a local path, not host:path.
                return null;
            }
            if (url.has_prefix ("/") || url.has_prefix ("./") || url.has_prefix ("../") || url.has_prefix ("~/")) {
                if (url.length <= 1 || url == "./" || url == "../" || url == "~/") {
                    return "Enter a repository path.";
                }
                return null;
            }
            int colon = url.index_of_char (':');
            if (colon >= 0) {
                if (" " in url || "\t" in url) {
                    return "Remote URL cannot contain spaces.";
                }
                string host_part = url.substring (0, colon);
                string path_part = url.substring (colon + 1);
                if (host_part.length == 0 || path_part.length == 0 || "/" in host_part) {
                    return "Use 'user@host:path' or a full URL like 'https://host/repo.git'.";
                }
                int at = host_part.index_of_char ('@');
                if (at == 0 || at == host_part.length - 1) {
                    return "Use 'user@host:path' with both user and host.";
                }
                return null;
            }
            return "Enter a valid remote URL (https://…, ssh://…, user@host:path, or local path).";
        }

        private static bool is_valid_url_scheme (string s) {
            if (s.length == 0 || !((char) s[0]).isalpha ()) {
                return false;
            }
            for (int i = 1; i < s.length; i++) {
                char c = (char) s[i];
                if (!c.isalnum () && c != '+' && c != '.' && c != '-') {
                    return false;
                }
            }
            return true;
        }

        /**
         * Validates `raw` format plus duplicate and folder-path collisions against existing
         * refs of `kind`. Pass `exclude_name` when renaming so the old name is ignored.
         */
        public static string? validate_unique_ref_name (
            Gee.List<Ref>? refs,
            RefKind kind,
            string noun,
            string cap_noun,
            string raw,
            string? exclude_name = null
        ) {
            string? fmt_err = validate_name (raw, cap_noun, kind == RefKind.LOCAL_BRANCH);
            if (fmt_err != null) {
                return fmt_err;
            }
            if (refs != null) {
                foreach (var rf in refs) {
                    if (rf.kind != kind) {
                        continue;
                    }
                    if (exclude_name != null && rf.short_name == exclude_name) {
                        continue;
                    }
                    if (rf.short_name == raw) {
                        return "%s '%s' already exists.".printf (cap_noun, raw);
                    }
                    if (rf.short_name.has_prefix (raw + "/") || raw.has_prefix (rf.short_name + "/")) {
                        string folder_conflict = rf.short_name.has_prefix (raw + "/") ? raw : rf.short_name;
                        return "A %s '%s' exists; '%s' can't be both a %s and a folder.".printf (
                            noun, rf.short_name, folder_conflict, noun
                        );
                    }
                }
            }
            return null;
        }

        private static string? validate_name (string? raw, string kind_label, bool reject_head) {
            if (raw == null || raw.length == 0) {
                return "%s name cannot be empty.".printf (kind_label);
            }
            if (raw != raw.strip ()) {
                return "%s name cannot start or end with whitespace.".printf (kind_label);
            }
            if (raw.has_prefix ("-")) {
                return "%s name cannot start with '-'.".printf (kind_label);
            }
            if (reject_head && raw == "HEAD") {
                return "'HEAD' is reserved and cannot be used as a branch name.";
            }
            if (raw == "@") {
                return "'@' is not a valid %s name.".printf (kind_label.ascii_down ());
            }
            if ("@{" in raw) {
                return "%s name cannot contain '@{'.".printf (kind_label);
            }
            if (".." in raw) {
                return "%s name cannot contain '..'.".printf (kind_label);
            }
            if ("//" in raw) {
                return "%s name cannot contain '//'.".printf (kind_label);
            }
            if (raw.has_prefix ("/") || raw.has_suffix ("/")) {
                return "%s name cannot start or end with '/'.".printf (kind_label);
            }
            if (raw.has_suffix (".")) {
                return "%s name cannot end with '.'.".printf (kind_label);
            }

            for (int i = 0; i < raw.length; i++) {
                uint8 ch = (uint8) raw[i];
                if (ch < 0x20 || ch == 0x7f) {
                    return "%s name cannot contain control characters.".printf (kind_label);
                }
                if (ch == ' ') {
                    return "%s name cannot contain spaces.".printf (kind_label);
                }
                if (ch == '~' || ch == '^' || ch == ':' || ch == '?' || ch == '*' || ch == '[' || ch == '\\') {
                    return "%s name cannot contain '%c'.".printf (kind_label, (char) ch);
                }
            }

            foreach (unowned string part in raw.split ("/")) {
                if (part.length == 0) {
                    return "%s name cannot contain empty path components.".printf (kind_label);
                }
                if (part.has_prefix (".")) {
                    return "Component '%s' cannot start with '.'.".printf (part);
                }
                if (part.has_suffix (".") || part.has_suffix (".lock")) {
                    return "Component '%s' cannot end with '.' or '.lock'.".printf (part);
                }
            }

            return null;
        }

        /**
         * Derives suggested branch prefixes (`feature/`, `bugfix/`, ...) ordered by how often
         * they appear across local and remote branches in `refs`, padded with standard defaults.
         */
        public static Gee.List<string> suggest_branch_prefixes (Gee.List<Ref>? refs, int max_items = 6) {
            var counts = new Gee.HashMap<string, int> ();
            if (refs != null) {
                foreach (var rf in refs) {
                    string? short_name = branch_short_name (rf);
                    if (short_name == null) {
                        continue;
                    }
                    int slash = short_name.index_of_char ('/');
                    if (slash <= 0) {
                        continue;
                    }
                    string prefix = short_name.substring (0, slash + 1);
                    counts.set (prefix, (counts.has_key (prefix) ? counts.get (prefix) : 0) + 1);
                }
            }

            var prefixes = new Gee.ArrayList<string> ();
            prefixes.add_all (counts.keys);
            prefixes.sort ((a, b) => {
                int ca = counts.get (a);
                int cb = counts.get (b);
                if (ca != cb) {
                    return (cb > ca) ? 1 : -1;
                }
                return strcmp (a, b);
            });

            var result = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (string p in prefixes) {
                if (result.size >= max_items) {
                    break;
                }
                if (seen.add (p)) {
                    result.add (p);
                }
            }
            foreach (unowned string def in DEFAULT_PREFIXES) {
                if (result.size >= max_items) {
                    break;
                }
                if (seen.add (def)) {
                    result.add (def);
                }
            }
            return result;
        }

        private static string? branch_short_name (Ref rf) {
            if (rf.kind == RefKind.LOCAL_BRANCH) {
                return rf.short_name;
            }
            if (rf.kind == RefKind.REMOTE_BRANCH && rf.symref_target == null) {
                if (rf.remote_name != null && rf.short_name.has_prefix (rf.remote_name + "/")) {
                    return rf.short_name.substring (rf.remote_name.length + 1);
                }
                int slash = rf.short_name.index_of_char ('/');
                return slash > 0 ? rf.short_name.substring (slash + 1) : rf.short_name;
            }
            return null;
        }

        /**
         * Strips embedded userinfo (`user:token@` or `user@`) from scheme URLs before displaying
         * them in alerts or dialogs, so embedded tokens are never shown verbatim.
         */
        public static string redact_url (string raw_url) {
            string u = raw_url.strip ();
            int scheme_sep = u.index_of ("://");
            if (scheme_sep < 0) {
                return u;
            }
            string after = u.substring (scheme_sep + 3);
            int slash = after.index_of_char ('/');
            string authority = (slash >= 0) ? after.substring (0, slash) : after;
            int at = authority.last_index_of_char ('@');
            if (at < 0) {
                return u;
            }
            string host_part = authority.substring (at + 1);
            string tail = (slash >= 0) ? after.substring (slash) : "";
            return "%s%s%s".printf (u.substring (0, scheme_sep + 3), host_part, tail);
        }

        /**
         * Builds a valid Git branch name under `nogit/agent/` from a human title
         * and session UUID.
         */
        public static string agent_branch_name (string title, string session_id) {
            var slug = new GLib.StringBuilder ();
            bool last_dash = false;
            string lower = title.down ().strip ();
            for (int i = 0; i < lower.length && slug.len < 32; i++) {
                char c = lower[i];
                if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
                    slug.append_c (c);
                    last_dash = false;
                } else if (!last_dash && slug.len > 0) {
                    slug.append_c ('-');
                    last_dash = true;
                }
            }
            while (slug.len > 0 && slug.str[slug.len - 1] == '-') {
                slug.truncate (slug.len - 1);
            }
            string short_id = session_id.length > 8 ? session_id.substring (0, 8) : session_id;
            string clean_id = "";
            for (int i = 0; i < short_id.length; i++) {
                char c = short_id[i];
                if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) {
                    clean_id += "%c".printf (c).down ();
                }
            }
            if (clean_id == "") {
                clean_id = "session";
            }
            string candidate = slug.len > 0
                ? "nogit/agent/%s-%s".printf (slug.str, clean_id)
                : "nogit/agent/%s".printf (clean_id);
            if (validate_branch_name (candidate) != null) {
                return "nogit/agent/%s".printf (clean_id);
            }
            return candidate;
        }
    }
}
