using NoGit.Core;

namespace NoGit.Services {

    /**
     * Saves which refs each repository's graph shows (the Branches panel's check boxes), one
     * JSON file per repository: `<config dir>/graph-filters/<sha1 of the canonical path>.json`.
     *
     * The state is view state, so it stays out of the repository's own git config: the list of
     * exceptions can hold thousands of names, and writing git config would trigger a refresh.
     * Writes are debounced and atomic. Every window of the same repository shares the state:
     * `state_changed` tells the others when one saves.
     */
    public class GraphFilterStore : GLib.Object {
        public const int SCHEMA_VERSION = 1;
        public const uint DEFAULT_SAVE_DEBOUNCE_MS = 500;

        /** Folder holding the files; unused with in_memory. */
        public string dir { get; construct; }
        /** Keep state for this process only (tests, non-persistent services). */
        public bool in_memory { get; construct; default = false; }
        public uint save_debounce_ms { get; construct; default = DEFAULT_SAVE_DEBOUNCE_MS; }

        /** `repo_key`'s state was saved by `origin` (another window should load it again). */
        public signal void state_changed (string repo_key, GLib.Object? origin);

        /* Latest state per repository key, loaded or saved. */
        private Gee.HashMap<string, Json.Object> cache = new Gee.HashMap<string, Json.Object> ();
        private Gee.HashSet<string> dirty = new Gee.HashSet<string> ();
        private Debouncer save_debouncer;

        public GraphFilterStore (string? config_dir = null, bool in_memory = false,
                                 uint save_debounce_ms = DEFAULT_SAVE_DEBOUNCE_MS) {
            Object (
                dir: GLib.Path.build_filename (RepositoryRegistry.resolve_config_dir (config_dir), "graph-filters"),
                in_memory: in_memory,
                save_debounce_ms: save_debounce_ms
            );
        }

        construct {
            save_debouncer = new Debouncer (save_debounce_ms);
            save_debouncer.triggered.connect (() => {
                flush ();
            });
        }

        /** The key of a repository: its canonical work tree (or git dir) path. */
        public static string key_for (RepoInfo info) {
            string? p = (info.work_tree ?? info.git_dir).get_path ();
            return p != null ? PathUtil.canonical_path (p) : "";
        }

        /** The file a repository's state is saved in. */
        public string path_for (string repo_key) {
            string name = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA1, repo_key) + ".json";
            return GLib.Path.build_filename (dir, name);
        }

        /** The saved state, or null when there is none (or the file is unreadable). */
        public Json.Object? load (string repo_key) {
            if (repo_key == "") {
                return null;
            }
            if (cache.has_key (repo_key)) {
                return cache.get (repo_key);
            }
            if (in_memory) {
                return null;
            }
            Json.Node? node = JsonStore.load_or_backup (path_for (repo_key));
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }
            var obj = node.get_object ();
            if (!obj.has_member ("version") || obj.get_int_member ("version") != SCHEMA_VERSION) {
                return null;
            }
            cache.set (repo_key, obj);
            return obj;
        }

        /** Records `state` for `repo_key`; written to disk after a short delay. */
        public void save (string repo_key, Json.Object state, GLib.Object? origin = null) {
            if (repo_key == "") {
                return;
            }
            state.set_int_member ("version", SCHEMA_VERSION);
            state.set_string_member ("path", repo_key);
            cache.set (repo_key, state);
            if (!in_memory) {
                dirty.add (repo_key);
                save_debouncer.trigger ();
            }
            state_changed (repo_key, origin);
        }

        /** Writes every pending state now (at shutdown). */
        public void flush () {
            save_debouncer.cancel ();
            if (in_memory || dirty.size == 0) {
                return;
            }
            var keys = new Gee.ArrayList<string> ();
            keys.add_all (dirty);
            dirty.clear ();
            foreach (string key in keys) {
                var root = new Json.Node (Json.NodeType.OBJECT);
                root.set_object (cache.get (key));
                try {
                    JsonStore.save_atomic (path_for (key), root);
                } catch (GLib.Error e) {
                    GLib.debug ("Unable to save graph filter for %s: %s", key, e.message);
                }
            }
        }
    }
}
