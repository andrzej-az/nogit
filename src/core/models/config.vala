namespace NoGit.Core {

    public enum ConfigScope {
        SYSTEM,
        GLOBAL,
        LOCAL,
        WORKTREE,
        COMMAND,
        UNKNOWN
    }

    public class ConfigEntry : GLib.Object {
        public ConfigScope scope { get; construct; }
        public string origin { get; construct; }
        public string key { get; construct; }
        public string? value { get; construct; }

        public ConfigEntry (ConfigScope scope, string origin, string key, string? value) {
            Object (scope: scope, origin: origin, key: key, value: value);
        }

        public bool equal_to (ConfigEntry? other) {
            if (other == null) {
                return false;
            }
            return scope == other.scope
                && origin == other.origin
                && key == other.key
                && value == other.value;
        }
    }

    public class ConfigSnapshot : GLib.Object {
        private Gee.ArrayList<ConfigEntry> _entries;

        public Gee.List<ConfigEntry> entries { owned get { return _entries.read_only_view; } }

        public ConfigSnapshot (Gee.List<ConfigEntry> entries) {
            _entries = new Gee.ArrayList<ConfigEntry> ();
            _entries.add_all (entries);
        }

        private static string canonical_key (string key) {
            int first_dot = key.index_of_char ('.');
            if (first_dot < 0) {
                return key.ascii_down ();
            }
            int last_dot = key.last_index_of_char ('.');
            string section = key.substring (0, first_dot).ascii_down ();
            if (first_dot == last_dot) {
                string variable = key.substring (first_dot + 1).ascii_down ();
                return "%s.%s".printf (section, variable);
            }
            string subsection = key.substring (first_dot + 1, last_dot - first_dot - 1);
            string variable = key.substring (last_dot + 1).ascii_down ();
            return "%s.%s.%s".printf (section, subsection, variable);
        }

        public string? get_string (string key) {
            string target = canonical_key (key);
            string? result = null;
            foreach (var e in _entries) {
                if (canonical_key (e.key) == target) {
                    result = e.value;
                }
            }
            return result;
        }

        public bool get_bool (string key, bool fallback = false) {
            string target = canonical_key (key);
            bool found = false;
            string? last_val = null;
            foreach (var e in _entries) {
                if (canonical_key (e.key) == target) {
                    found = true;
                    last_val = e.value;
                }
            }
            if (!found) {
                return fallback;
            }
            if (last_val == null) {
                // Value-less key in git config (e.g. `[section] key`) means true.
                return true;
            }
            string lower = last_val.strip ().ascii_down ();
            if (lower == "true" || lower == "yes" || lower == "on" || lower == "1") {
                return true;
            }
            if (lower == "false" || lower == "no" || lower == "off" || lower == "0" || lower == "") {
                return false;
            }
            return fallback;
        }

        public Gee.List<string> get_all (string key) {
            string target = canonical_key (key);
            var result = new Gee.ArrayList<string> ();
            foreach (var e in _entries) {
                if (canonical_key (e.key) == target && e.value != null) {
                    result.add (e.value);
                }
            }
            return result.read_only_view;
        }

        public bool equal_to (ConfigSnapshot? other) {
            if (other == null || _entries.size != other._entries.size) {
                return false;
            }
            for (int i = 0; i < _entries.size; i++) {
                if (!_entries.get (i).equal_to (other._entries.get (i))) {
                    return false;
                }
            }
            return true;
        }
    }
}
