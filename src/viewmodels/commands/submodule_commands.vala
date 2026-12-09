using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum SubmoduleGuardActionKind {
        UPDATE,
        UPDATE_REMOTE,
        DEINIT,
        REMOVE,
        SWITCH_OR_PULL
    }

    /** Plan returned after inspecting detached commits and uncommitted work inside target submodules. */
    public class SubmoduleGuardPlan : GLib.Object {
        public SubmoduleGuardActionKind kind { get; construct; }
        public Gee.List<string> paths { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.List<SubmoduleRisk> risks { get; private set; default = new Gee.ArrayList<SubmoduleRisk> (); }
        public bool has_risk {
            get {
                foreach (var r in risks) {
                    if (r.has_risk) {
                        return true;
                    }
                }
                return false;
            }
        }
        public SubmoduleRisk? first_detached_risk {
            owned get {
                foreach (var r in risks) {
                    if (r.has_detached_commits) {
                        return r;
                    }
                }
                return null;
            }
        }
        public string? first_at_risk_worktree {
            owned get {
                foreach (var r in risks) {
                    if (r.has_risk && r.work_tree_path != null && r.work_tree_path != "") {
                        return r.work_tree_path;
                    }
                }
                return null;
            }
        }

        public SubmoduleGuardPlan (
            SubmoduleGuardActionKind kind,
            string[]? paths,
            Gee.List<SubmoduleRisk> risks
        ) {
            Object (kind: kind);
            if (paths != null) {
                foreach (string p in paths) {
                    this.paths.add (p);
                }
            }
            this.risks.add_all (risks);
        }

        public string title () {
            switch (kind) {
                case SubmoduleGuardActionKind.UPDATE_REMOTE:
                    return _("Update Submodules to Remote Branch?");
                case SubmoduleGuardActionKind.DEINIT:
                    return _("Deinitialise Submodule?");
                case SubmoduleGuardActionKind.REMOVE:
                    return _("Remove Submodule?");
                case SubmoduleGuardActionKind.SWITCH_OR_PULL:
                    return _("Update Submodules with Local Work?");
                case SubmoduleGuardActionKind.UPDATE:
                default:
                    return _("Update Submodules?");
            }
        }

        public string summary_body () {
            var lines = new Gee.ArrayList<string> ();
            lines.add (_("This operation will move HEAD or reset working files in:"));
            foreach (var r in risks) {
                if (!r.has_risk) {
                    continue;
                }
                var details = new Gee.ArrayList<string> ();
                if (r.detached_commit_count > 0) {
                    details.add (ngettext (
                        "%u detached commit not on any branch",
                        "%u detached commits not on any branch",
                        (ulong) r.detached_commit_count
                    ).printf (r.detached_commit_count));
                }
                if (r.modified_count > 0) {
                    details.add (ngettext (
                        "%u modified file",
                        "%u modified files",
                        (ulong) r.modified_count
                    ).printf (r.modified_count));
                }
                if (r.untracked_count > 0) {
                    details.add (ngettext (
                        "%u untracked file",
                        "%u untracked files",
                        (ulong) r.untracked_count
                    ).printf (r.untracked_count));
                }
                lines.add ("• %s (%s)".printf (r.path, string.joinv (", ", details.to_array ())));
                int shown = 0;
                foreach (string dc in r.detached_commits) {
                    if (shown >= 3) {
                        break;
                    }
                    lines.add ("    %s".printf (dc));
                    shown++;
                }
            }
            lines.add ("");
            lines.add (_("Create a branch inside the submodule first so detached commits aren't stranded, or continue anyway."));
            return string.joinv ("\n", lines.to_array ());
        }
    }

    /** Inspection result for step 2 of removing a submodule (optional `.git/modules/<name>` cleanup). */
    public class SubmoduleRemoveInfo : GLib.Object {
        public string name { get; construct; }
        public string path { get; construct; }
        public string? modules_dir_path { get; construct; default = null; }
        public uint64 modules_dir_bytes { get; construct; default = 0; }
        public bool modules_dir_exists { get { return modules_dir_path != null && GLib.FileUtils.test (modules_dir_path, GLib.FileTest.EXISTS); } }
        public SubmoduleRisk? risk { get; construct; default = null; }
        public Gee.List<string> unpushed_branches { get; private set; default = new Gee.ArrayList<string> (); }

        public SubmoduleRemoveInfo (
            string name,
            string path,
            string? modules_dir_path,
            uint64 modules_dir_bytes,
            SubmoduleRisk? risk,
            Gee.List<string>? unpushed_branches = null
        ) {
            Object (
                name: name,
                path: path,
                modules_dir_path: modules_dir_path,
                modules_dir_bytes: modules_dir_bytes,
                risk: risk
            );
            if (unpushed_branches != null) {
                this.unpushed_branches.add_all (unpushed_branches);
            }
        }
    }

    public class DeleteModulesOutcome : GLib.Object {
        public bool deleted { get; construct; default = false; }
        public bool cancelled { get; construct; default = false; }
        public bool needs_permanent_confirm { get; construct; default = false; }
        public string? error_message { get; construct; default = null; }

        public DeleteModulesOutcome (
            bool deleted,
            bool cancelled = false,
            bool needs_permanent_confirm = false,
            string? error_message = null
        ) {
            Object (
                deleted: deleted,
                cancelled: cancelled,
                needs_permanent_confirm: needs_permanent_confirm,
                error_message: error_message
            );
        }
    }

    /**
     * Coordinator for submodule operations: detached-work guard planning, add/init/update/deinit/
     * two-step remove, sync, and set-branch.
     */
    public class SubmoduleCommands : GLib.Object {

        private static void collect_out_of_sync_recursive (
            Gee.List<SubmoduleInfo>? list,
            Gee.ArrayList<string> out_paths
        ) {
            if (list == null) {
                return;
            }
            foreach (var sm in list) {
                if (sm.state == SubmoduleState.OUT_OF_DATE) {
                    out_paths.add (sm.path);
                }
                if (sm.children.size > 0) {
                    collect_out_of_sync_recursive (sm.children, out_paths);
                }
            }
        }

        private static void collect_all_submodules_recursive (
            Gee.List<SubmoduleInfo>? list,
            Gee.ArrayList<SubmoduleInfo> out_list
        ) {
            if (list == null) {
                return;
            }
            foreach (var sm in list) {
                out_list.add (sm);
                if (sm.children.size > 0) {
                    collect_all_submodules_recursive (sm.children, out_list);
                }
            }
        }

        private static bool opt_oids_equal (Oid? a, Oid? b) {
            if (a == null && b == null) {
                return true;
            }
            if (a == null || b == null) {
                return false;
            }
            return Oid.equal ((Oid) a, (Oid) b);
        }

        public static Gee.HashMap<string, Oid?> snapshot_recorded_oids (RepositorySession session) {
            var map = new Gee.HashMap<string, Oid?> ();
            if (session.submodules == null) {
                return map;
            }
            var flat = new Gee.ArrayList<SubmoduleInfo> ();
            collect_all_submodules_recursive (session.submodules, flat);
            foreach (var sm in flat) {
                map.set (sm.path, sm.recorded_oid);
            }
            return map;
        }

        /**
         * Returns initialised, non-staged submodules whose parent pointer changed across a pull and
         * still need updating, leaving user-moved or staged pointers alone while keeping moved
         * pointers subject to the detached-work guard.
         */
        public static string[] changed_submodules_after_pull (
            RepositorySession session,
            Gee.HashMap<string, Oid?> before_recorded
        ) {
            var res = new Gee.ArrayList<string> ();
            if (session.submodules == null) {
                return res.to_array ();
            }
            var staged_paths = new Gee.HashSet<string> ();
            if (session.status != null && session.status.entries != null) {
                foreach (var st in session.status.entries) {
                    if (st.is_submodule && st.staged) {
                        staged_paths.add (st.path);
                    }
                }
            }
            var flat = new Gee.ArrayList<SubmoduleInfo> ();
            collect_all_submodules_recursive (session.submodules, flat);
            foreach (var sm in flat) {
                if (sm.state == SubmoduleState.UNINITIALIZED
                    || sm.state == SubmoduleState.MISSING
                    || sm.state == SubmoduleState.CONFLICT) {
                    continue;
                }
                if (staged_paths.contains (sm.path)) {
                    continue;
                }
                bool pointer_changed = before_recorded.has_key (sm.path)
                    ? !opt_oids_equal (before_recorded.get (sm.path), sm.recorded_oid)
                    : (sm.recorded_oid != null);
                if (!pointer_changed) {
                    continue;
                }
                if (!opt_oids_equal (sm.checked_out_oid, sm.recorded_oid)) {
                    res.add (sm.path);
                }
            }
            return res.to_array ();
        }

        /**
         * Post-pull submodule update for callers that can't show the detached-work guard dialog
         * (Sync, the Pull dialog view model). Updates only changed submodules the guard finds
         * safe; risky ones are left out of sync for the sync banner. Returns null if nothing ran.
         */
        public static async OpOutcome? update_after_pull_unattended (
            RepositorySession session,
            Gee.HashMap<string, Oid?> before_recorded
        ) {
            string[] changed = changed_submodules_after_pull (session, before_recorded);
            if (changed.length == 0) {
                return null;
            }
            var plan = yield plan_guard (session, SubmoduleGuardActionKind.SWITCH_OR_PULL, changed);
            var risky = new Gee.HashSet<string> ();
            foreach (var r in plan.risks) {
                if (r.has_risk) {
                    risky.add (r.path);
                }
            }
            var safe = new Gee.ArrayList<string> ();
            foreach (string p in changed) {
                if (!risky.contains (p)) {
                    safe.add (p);
                }
            }
            if (safe.size == 0) {
                return null;
            }
            return yield run_init_update (session, safe.to_array (), false, true, SubmoduleUpdateMode.RECORDED);
        }

        public static bool is_recursive_switch_active (RepositorySession session) {
            return session.config != null
                && session.config.get_bool ("submodule.recurse", false)
                && session.submodules != null
                && session.submodules.size > 0;
        }

        private static Oid? resolve_switch_target_oid (RepositorySession session, SwitchTarget target) {
            if (target.commit != null) {
                return target.commit;
            }
            if (session.refs == null) {
                return null;
            }
            foreach (var rf in session.refs) {
                if (target.local_branch != null && rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == target.local_branch) {
                    return rf.target;
                }
                if (target.remote_branch != null && rf.kind == RefKind.REMOTE_BRANCH && rf.short_name == target.remote_branch) {
                    return rf.target;
                }
            }
            return null;
        }

        public static async SubmoduleGuardPlan plan_recursive_switch_guard (
            RepositorySession session,
            SwitchTarget target
        ) {
            if (!is_recursive_switch_active (session)) {
                return new SubmoduleGuardPlan (SubmoduleGuardActionKind.SWITCH_OR_PULL, null, new Gee.ArrayList<SubmoduleRisk> ());
            }
            Oid? head_oid = (session.head != null) ? session.head.oid : null;
            Oid? target_oid = resolve_switch_target_oid (session, target);
            if (head_oid != null && target_oid != null) {
                if (Oid.equal ((Oid) head_oid, (Oid) target_oid)) {
                    return new SubmoduleGuardPlan (SubmoduleGuardActionKind.SWITCH_OR_PULL, null, new Gee.ArrayList<SubmoduleRisk> ());
                }
                try {
                    var init_map = new Gee.HashSet<string> ();
                    var flat = new Gee.ArrayList<SubmoduleInfo> ();
                    collect_all_submodules_recursive (session.submodules, flat);
                    foreach (var sm in flat) {
                        if (sm.state != SubmoduleState.UNINITIALIZED && sm.state != SubmoduleState.MISSING) {
                            init_map.add (sm.path);
                        }
                    }
                    var spec = new DiffSpec () {
                        kind = DiffKind.RANGE,
                        oid_a = head_oid,
                        oid_b = target_oid
                    };
                    var diffs = yield session.backend.diff (session.info, spec);
                    var touched = new Gee.ArrayList<string> ();
                    foreach (var fd in diffs) {
                        string fp = fd.new_path ?? fd.old_path ?? "";
                        if (fp != "" && init_map.contains (fp)) {
                            touched.add (fp);
                        }
                    }
                    if (touched.size == 0) {
                        return new SubmoduleGuardPlan (SubmoduleGuardActionKind.SWITCH_OR_PULL, null, new Gee.ArrayList<SubmoduleRisk> ());
                    }
                    return yield plan_guard (session, SubmoduleGuardActionKind.SWITCH_OR_PULL, touched.to_array ());
                } catch (GLib.Error e) {
                    // Fall through to full initialised submodule inspection
                }
            }
            return yield plan_guard (session, SubmoduleGuardActionKind.SWITCH_OR_PULL, null);
        }

        public static async Oid? resolve_discard_target_oid (
            RepositorySession session,
            string sub_path,
            bool is_staged
        ) {
            if (!is_staged && session.submodules != null) {
                var flat = new Gee.ArrayList<SubmoduleInfo> ();
                collect_all_submodules_recursive (session.submodules, flat);
                foreach (var sm in flat) {
                    if (sm.path == sub_path) {
                        return sm.recorded_oid;
                    }
                }
            }
            if (is_staged) {
                try {
                    var spec = new DiffSpec () { kind = DiffKind.INDEX_VS_HEAD };
                    spec.paths.add (sub_path);
                    var diffs = yield session.backend.diff (session.info, spec);
                    foreach (var fd in diffs) {
                        string fp = fd.new_path ?? fd.old_path ?? "";
                        if (fp != sub_path) {
                            continue;
                        }
                        foreach (var hunk in fd.hunks) {
                            foreach (var line in hunk.lines) {
                                if (line.kind == DiffLineKind.REMOVED && line.text.has_prefix ("Subproject commit ")) {
                                    string rest = line.text.substring ("Subproject commit ".length).strip ();
                                    if (rest.has_suffix ("-dirty")) {
                                        rest = rest.substring (0, rest.length - "-dirty".length);
                                    }
                                    var parsed = Oid.parse (rest);
                                    if (parsed != null) {
                                        return parsed;
                                    }
                                }
                            }
                        }
                    }
                } catch (GLib.Error e) {
                    // fall back below
                }
            }
            return null;
        }

        public static async OpOutcome discard_submodule_pointers (
            RepositorySession session,
            string[] paths,
            Gee.List<string>? staged_paths = null
        ) {
            if (session.operations == null) {
                return ops_unavailable ();
            }
            var copy_paths = new Gee.ArrayList<string> ();
            foreach (string p in paths) {
                if (p != "") {
                    copy_paths.add (p);
                }
            }
            if (staged_paths != null && staged_paths.size > 0) {
                var unstage_out = yield session.operations.unstage (staged_paths);
                if (!unstage_out.ok) {
                    return unstage_out;
                }
                yield session.refresh_now (RefreshScope.SUBMODULES | RefreshScope.STATUS);
            }
            return yield run_init_update (
                session,
                copy_paths.size > 0 ? copy_paths.to_array () : null,
                false,
                true,
                SubmoduleUpdateMode.RECORDED
            );
        }

        public static async SubmoduleGuardPlan plan_guard (
            RepositorySession session,
            SubmoduleGuardActionKind kind,
            string[]? paths = null
        ) {
            var copy_paths = new Gee.ArrayList<string> ();
            if (paths != null) {
                foreach (string p in paths) {
                    if (p != "") {
                        copy_paths.add (p);
                    }
                }
            } else if (kind == SubmoduleGuardActionKind.UPDATE && session.submodules != null) {
                // Only out-of-sync submodules move on `submodule update`; skip clean in-sync ones.
                collect_out_of_sync_recursive (session.submodules, copy_paths);
                if (copy_paths.size == 0) {
                    return new SubmoduleGuardPlan (kind, null, new Gee.ArrayList<SubmoduleRisk> ());
                }
            }
            var risks = new Gee.ArrayList<SubmoduleRisk> ();
            try {
                string[]? arg = copy_paths.size > 0 ? copy_paths.to_array () : null;
                var list = yield session.backend.inspect_submodule_risks (session.info, arg);
                risks.add_all (list);
            } catch (GLib.Error e) {
                // Best-effort guard inspection
            }
            return new SubmoduleGuardPlan (kind, copy_paths.size > 0 ? copy_paths.to_array () : null, risks);
        }

        private static OpOutcome ops_unavailable () {
            return new OpOutcome (
                OpOutcomeKind.FAILED,
                _("Submodule Operation"),
                OpStatus.OK,
                new GitError.FAILED (_("Repository operations unavailable."))
            );
        }

        public static async OpOutcome run_init_update (
            RepositorySession session,
            string[]? paths = null,
            bool init = true,
            bool recursive = true,
            SubmoduleUpdateMode mode = SubmoduleUpdateMode.RECORDED
        ) {
            if (session.operations == null) {
                return ops_unavailable ();
            }
            var copy = new Gee.ArrayList<string> ();
            if (paths != null) {
                foreach (string p in paths) {
                    if (p != "") {
                        copy.add (p);
                    }
                }
            }
            var req = new SubmoduleUpdateRequest () {
                paths = copy.size > 0 ? copy.to_array () : null,
                init = init,
                recursive = recursive,
                mode = mode
            };
            return yield session.operations.submodule_init_update (req);
        }

        public static async OpOutcome run_deinit (
            RepositorySession session,
            string path,
            bool force = false
        ) {
            if (session.operations == null) {
                return ops_unavailable ();
            }
            return yield session.operations.submodule_deinit (path, force);
        }

        public static async OpOutcome run_sync (
            RepositorySession session,
            string? path = null,
            bool recursive = false
        ) {
            if (session.operations == null) {
                return ops_unavailable ();
            }
            return yield session.operations.submodule_sync (path, recursive);
        }

        public static async OpOutcome run_set_branch (
            RepositorySession session,
            string path,
            string? branch
        ) {
            if (session.operations == null) {
                return ops_unavailable ();
            }
            return yield session.operations.submodule_set_branch (path, branch);
        }

        public static async SubmoduleRemoveInfo inspect_remove (
            RepositorySession session,
            string sub_path
        ) {
            string name = sub_path;
            if (session.submodules != null) {
                var all = new Gee.ArrayList<SubmoduleInfo> ();
                foreach (var s in session.submodules) {
                    s.collect_recursive (all);
                }
                foreach (var sm in all) {
                    if (sm.path == sub_path && sm.name != "") {
                        name = sm.name;
                        break;
                    }
                }
            }
            SubmoduleRisk? risk = null;
            try {
                var list = yield session.backend.inspect_submodule_risks (session.info, { sub_path });
                if (list.size > 0) {
                    risk = list.get (0);
                }
            } catch (GLib.Error e) {
            }

            string? mod_dir = null;
            uint64 bytes = 0;
            var unpushed_branches = new Gee.ArrayList<string> ();
            string? common_path = session.info.common_dir.get_path ();
            if (common_path != null) {
                string modules_root = GLib.Path.build_filename (common_path, "modules");
                string candidate = GLib.Path.build_filename (modules_root, name);
                if (GLib.FileUtils.test (candidate, GLib.FileTest.EXISTS)) {
                    string canon_root = PathUtil.canonical_path (modules_root);
                    string canon_target = PathUtil.canonical_path (candidate);
                    string root_prefix = canon_root.has_suffix ("/") ? canon_root : canon_root + "/";
                    if (canon_target.has_prefix (root_prefix) && canon_target != canon_root) {
                        mod_dir = canon_target;
                        bytes = measure_dir_bytes (canon_target);
                        try {
                            var ub = yield session.backend.submodule_unpushed_branches (session.info, canon_target);
                            unpushed_branches.add_all (ub);
                        } catch (GLib.Error e) {
                        }
                    }
                }
            }

            return new SubmoduleRemoveInfo (name, sub_path, mod_dir, bytes, risk, unpushed_branches);
        }

        /** Step 1: removes submodule from worktree, `.gitmodules`, and `.git/config` while keeping `.git/modules/<name>`. */
        public static async OpOutcome run_remove_worktree (
            RepositorySession session,
            string path,
            bool force = false
        ) {
            if (session.operations == null) {
                return ops_unavailable ();
            }
            return yield session.operations.submodule_remove (path, force, false);
        }

        /**
         * Step 2 (optional, after explicit user confirmation): moves `.git/modules/<name>` to
         * Trash via RepositoryOperations + TrashService. Never deletes silently if Trash fails
         * or is cancelled; returns `needs_permanent_confirm = true` instead.
         */
        public static async DeleteModulesOutcome delete_modules_dir (
            RepositorySession session,
            SubmoduleRemoveInfo info,
            bool allow_permanent = false
        ) {
            if (info.modules_dir_path == null || !GLib.FileUtils.test (info.modules_dir_path, GLib.FileTest.EXISTS)) {
                return new DeleteModulesOutcome (false);
            }
            if (session.operations == null) {
                return new DeleteModulesOutcome (false, false, false, _("Repository operations unavailable."));
            }
            var outcome = yield session.operations.delete_submodule_modules_dir (
                info.modules_dir_path, allow_permanent
            );
            if (outcome.ok) {
                return new DeleteModulesOutcome (true);
            }
            if (outcome.error is GLib.IOError.CANCELLED) {
                return new DeleteModulesOutcome (false, true);
            }
            string msg = outcome.error != null ? outcome.error.message : _("Unable to move folder to Trash.");
            return new DeleteModulesOutcome (false, false, !allow_permanent, msg);
        }

        private static uint64 measure_dir_bytes (string path) {
            uint64 total = 0;
            try {
                var dir = GLib.Dir.open (path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    string child = GLib.Path.build_filename (path, name);
                    if (GLib.FileUtils.test (child, GLib.FileTest.IS_SYMLINK)) {
                        continue;
                    }
                    if (GLib.FileUtils.test (child, GLib.FileTest.IS_DIR)) {
                        total += measure_dir_bytes (child);
                    } else {
                        var f = GLib.File.new_for_path (child);
                        var fi = f.query_info (GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE);
                        total += (uint64) fi.get_size ();
                    }
                }
            } catch (GLib.Error e) {
            }
            return total;
        }
    }
}
