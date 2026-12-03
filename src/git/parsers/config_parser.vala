using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git config -z --list --show-origin --show-scope`.
     */
    public class ConfigParser : GLib.Object {

        public static ConfigSnapshot parse_bytes (GLib.Bytes bytes) throws GitError {
            return parse_records (ParserUtil.split_nul_bytes (bytes));
        }

        public static ConfigSnapshot parse_records (string[] records) throws GitError {
            if (records.length % 3 != 0) {
                throw new GitError.PARSE (
                    "Expected multiple of 3 NUL records from git config -z, got %d", records.length
                );
            }
            var entries = new Gee.ArrayList<ConfigEntry> ();
            for (int i = 0; i < records.length; i += 3) {
                ConfigScope scope = parse_scope (records[i]);
                string origin = records[i + 1];
                string kv = records[i + 2];
                int nl = kv.index_of_char ('\n');
                string key;
                string? val;
                if (nl < 0) {
                    key = kv;
                    val = null;
                } else {
                    key = kv.substring (0, nl);
                    val = kv.substring (nl + 1);
                }
                if (key.length == 0) {
                    throw new GitError.PARSE ("Empty config key in entry %d", i / 3);
                }
                entries.add (new ConfigEntry (scope, origin, key, val));
            }
            return new ConfigSnapshot (entries);
        }

        private static ConfigScope parse_scope (string scope) {
            switch (scope) {
                case "system": return ConfigScope.SYSTEM;
                case "global": return ConfigScope.GLOBAL;
                case "local": return ConfigScope.LOCAL;
                case "worktree": return ConfigScope.WORKTREE;
                case "command": return ConfigScope.COMMAND;
                default: return ConfigScope.UNKNOWN;
            }
        }
    }
}
