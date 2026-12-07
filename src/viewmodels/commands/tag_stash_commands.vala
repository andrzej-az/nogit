using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** Parsed target payload (`"index|oid_hex"`) for indexed stash actions. */
    public class StashTarget : GLib.Object {
        public int index { get; construct; }
        public Oid? expected_oid { get; construct; default = null; }

        public StashTarget (int index, Oid? expected_oid = null) {
            Object (index: index, expected_oid: expected_oid);
        }
    }

    /** Result of resolving a stash commit for inspection. */
    public class StashInspectResult : GLib.Object {
        public Commit? commit { get; construct; default = null; }
        public string? error_message { get; construct; default = null; }

        public StashInspectResult (Commit? commit = null, string? error_message = null) {
            Object (commit: commit, error_message: error_message);
        }
    }

    /**
     * Headless command helpers for tag creation/deletion and stash save, apply/pop, drop, and
     * inspection (including stale-OID formatting and safety checks).
     */
    public class TagStashCommands : GLib.Object {

        public static bool parse_stash_target (string? raw, out int index, out Oid? expected_oid) {
            index = -1;
            expected_oid = null;
            if (raw == null) {
                return false;
            }
            string[] parts = raw.split ("|", 2);
            int64 parsed = 0;
            if (parts.length == 0 || !int64.try_parse (parts[0], out parsed) || parsed < 0) {
                return false;
            }
            index = (int) parsed;
            if (parts.length == 2 && parts[1] != "") {
                expected_oid = Oid.parse (parts[1]);
                if (expected_oid == null) {
                    return false;
                }
            }
            return true;
        }

        /** Human-readable description of a stash slot, omitting the cached message if its OID moved. */
        public static string format_stash_detail (
            BranchesPanelViewModel branches,
            int index,
            Oid? expected_oid
        ) {
            var entry = branches.stash_at (index);
            if (entry != null && (expected_oid == null || Oid.equal (entry.oid, expected_oid))) {
                return "stash@{%d}: %s".printf (entry.index, entry.message);
            }
            return "stash@{%d}".printf (index);
        }

        public static async OpOutcome? create_tag (
            RepositorySession session,
            Oid target,
            string raw_name,
            string? raw_message = null
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            string name = raw_name.strip ();
            string? msg = (raw_message != null && raw_message.strip () != "") ? raw_message.strip () : null;
            return yield ops.create_tag (name, target.hex, msg);
        }

        public static async OpOutcome? delete_tag (RepositorySession session, string name) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.delete_tag (name);
        }

        public static async OpOutcome? save_stash (
            RepositorySession session,
            string? raw_message,
            bool include_untracked,
            bool keep_index
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            string? msg = (raw_message != null && raw_message.strip () != "") ? raw_message.strip () : null;
            return yield ops.stash_push (msg, include_untracked, keep_index);
        }

        public static async OpOutcome? apply_stash (
            RepositorySession session,
            int index,
            bool pop,
            Oid? expected_oid = null
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.stash_apply (index, pop, expected_oid);
        }

        public static async OpOutcome? drop_stash (
            RepositorySession session,
            int index,
            Oid? expected_oid = null
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.stash_drop (index, expected_oid);
        }

        public static async StashInspectResult load_stash_commit (
            RepositorySession session,
            Oid stash_oid
        ) {
            try {
                var det = yield session.backend.commit_details (session.info, stash_oid);
                return new StashInspectResult (det.commit);
            } catch (GLib.Error e) {
                return new StashInspectResult (null, e.message);
            }
        }
    }
}
