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
    }
}
