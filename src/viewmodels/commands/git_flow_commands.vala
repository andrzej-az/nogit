using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum GitFlowKind {
        NONE,
        FEATURE,
        RELEASE,
        HOTFIX;

        public string to_str () {
            switch (this) {
                case FEATURE: return "feature";
                case RELEASE: return "release";
                case HOTFIX: return "hotfix";
                default: return "none";
            }
        }

        public static GitFlowKind parse (string s) {
            switch (s.ascii_down ()) {
                case "feature": return FEATURE;
                case "release": return RELEASE;
                case "hotfix": return HOTFIX;
                default: return NONE;
            }
        }
    }

    /** Git-flow AVH-compatible configuration stored in `.git/config`. */
    public class GitFlowConfig : GLib.Object {
        public string master_branch { get; set; default = "main"; }
        public string develop_branch { get; set; default = "develop"; }
        public string prefix_feature { get; set; default = "feature/"; }
        public string prefix_release { get; set; default = "release/"; }
        public string prefix_hotfix { get; set; default = "hotfix/"; }
        public string prefix_support { get; set; default = "support/"; }
        public string prefix_versiontag { get; set; default = ""; }
        public bool has_explicit_config { get; set; default = false; }
        public bool master_exists { get; set; default = false; }
        public bool develop_exists { get; set; default = false; }

        public bool is_initialized {
            get { return has_explicit_config && master_exists && develop_exists; }
        }

        public string prefix_for (GitFlowKind kind) {
            switch (kind) {
                case GitFlowKind.FEATURE: return prefix_feature;
                case GitFlowKind.RELEASE: return prefix_release;
                case GitFlowKind.HOTFIX: return prefix_hotfix;
                default: return "";
            }
        }

        public static GitFlowConfig load (RepositorySession session) {
            var cfg = new GitFlowConfig ();
            var has_master = false;
            var has_develop = false;

            if (session.config != null) {
                string? m = session.config.get_string ("gitflow.branch.master");
                if (m != null && m.strip () != "") {
                    cfg.master_branch = m.strip ();
                    has_master = true;
                }
                string? d = session.config.get_string ("gitflow.branch.develop");
                if (d != null && d.strip () != "") {
                    cfg.develop_branch = d.strip ();
                    has_develop = true;
                }
                string? pf = session.config.get_string ("gitflow.prefix.feature");
                if (pf != null && pf != "") cfg.prefix_feature = pf;
                string? pr = session.config.get_string ("gitflow.prefix.release");
                if (pr != null && pr != "") cfg.prefix_release = pr;
                string? ph = session.config.get_string ("gitflow.prefix.hotfix");
                if (ph != null && ph != "") cfg.prefix_hotfix = ph;
                string? ps = session.config.get_string ("gitflow.prefix.support");
                if (ps != null && ps != "") cfg.prefix_support = ps;
                string? pv = session.config.get_string ("gitflow.prefix.versiontag");
                if (pv != null) cfg.prefix_versiontag = pv;
            }
            cfg.has_explicit_config = has_master && has_develop;

            var local_branches = new Gee.HashSet<string> ();
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH) {
                        local_branches.add (rf.short_name);
                    }
                }
            }
            if (!has_master) {
                if ("main" in local_branches) {
                    cfg.master_branch = "main";
                } else if ("master" in local_branches) {
                    cfg.master_branch = "master";
                } else if (local_branches.size > 0) {
                    foreach (string lb in local_branches) {
                        if (lb != cfg.develop_branch) {
                            cfg.master_branch = lb;
                            break;
                        }
                    }
                }
            }
            cfg.master_exists = cfg.master_branch in local_branches;
            cfg.develop_exists = cfg.develop_branch in local_branches;
            return cfg;
        }

        public async OpOutcome? save_and_init (RepositorySession session) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            string master = master_branch.strip ();
            string develop = develop_branch.strip ();
            if (master == "" || develop == "" || master == develop) {
                return null;
            }

            // Create develop from master if missing
            bool dev_present = false;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == develop) {
                        dev_present = true;
                        break;
                    }
                }
            }
            if (!dev_present) {
                var br_out = yield ops.create_branch (develop, master, false);
                if (!br_out.ok) {
                    return br_out;
                }
            }

            string[,] kv = {
                { "gitflow.branch.master", master },
                { "gitflow.branch.develop", develop },
                { "gitflow.prefix.feature", prefix_feature },
                { "gitflow.prefix.release", prefix_release },
                { "gitflow.prefix.hotfix", prefix_hotfix },
                { "gitflow.prefix.support", prefix_support },
                { "gitflow.prefix.versiontag", prefix_versiontag }
            };
            OpOutcome? last = null;
            for (int i = 0; i < kv.length[0]; i++) {
                last = yield ops.set_config (kv[i, 0], kv[i, 1]);
                if (!last.ok) {
                    return last;
                }
            }
            has_explicit_config = true;
            master_exists = true;
            develop_exists = true;
            yield session.refresh_now (RefreshScope.CONFIG | RefreshScope.REFS | RefreshScope.HEAD);
            return last;
        }
    }

    /** Serializable resumable state for multi-step Git-Flow finish (`.git/nogit-flow-finish`). */
    public class GitFlowFinishState : GLib.Object {
        public GitFlowKind kind { get; set; default = GitFlowKind.FEATURE; }
        public string branch { get; set; default = ""; }
        public string short_name { get; set; default = ""; }
        public string master { get; set; default = "main"; }
        public string develop { get; set; default = "develop"; }
        public string tag_name { get; set; default = ""; }
        public string tag_message { get; set; default = ""; }
        public bool keep_branch { get; set; default = false; }
        public bool push_after { get; set; default = false; }
        public Gee.ArrayList<string> steps { get; private set; default = new Gee.ArrayList<string> (); }

        public static string? file_path_for (RepositorySession session) {
            string? git_path = session.info.git_dir.get_path ();
            return (git_path != null) ? GLib.Path.build_filename (git_path, "nogit-flow-finish") : null;
        }

        public bool save (RepositorySession session) {
            string? path = file_path_for (session);
            if (path == null) {
                return false;
            }
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("kind"); b.add_string_value (kind.to_str ());
            b.set_member_name ("branch"); b.add_string_value (branch);
            b.set_member_name ("short_name"); b.add_string_value (short_name);
            b.set_member_name ("master"); b.add_string_value (master);
            b.set_member_name ("develop"); b.add_string_value (develop);
            b.set_member_name ("tag_name"); b.add_string_value (tag_name);
            b.set_member_name ("tag_message"); b.add_string_value (tag_message);
            b.set_member_name ("keep_branch"); b.add_boolean_value (keep_branch);
            b.set_member_name ("push_after"); b.add_boolean_value (push_after);
            b.set_member_name ("steps");
            b.begin_array ();
            foreach (string st in steps) {
                b.add_string_value (st);
            }
            b.end_array ();
            b.end_object ();

            var gen = new Json.Generator ();
            gen.set_root (b.get_root ());
            try {
                GLib.FileUtils.set_contents (path, gen.to_data (null));
                return true;
            } catch (GLib.Error e) {
                return false;
            }
        }

        public static GitFlowFinishState? load (RepositorySession session) {
            string? path = file_path_for (session);
            if (path == null || !GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                return null;
            }
            try {
                string raw;
                GLib.FileUtils.get_contents (path, out raw);
                var p = new Json.Parser ();
                p.load_from_data (raw, -1);
                var root = p.get_root ();
                if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                    return null;
                }
                var obj = root.get_object ();
                var st = new GitFlowFinishState ();
                if (obj.has_member ("kind")) st.kind = GitFlowKind.parse (obj.get_string_member ("kind"));
                if (obj.has_member ("branch")) st.branch = obj.get_string_member ("branch");
                if (obj.has_member ("short_name")) st.short_name = obj.get_string_member ("short_name");
                if (obj.has_member ("master")) st.master = obj.get_string_member ("master");
                if (obj.has_member ("develop")) st.develop = obj.get_string_member ("develop");
                if (obj.has_member ("tag_name")) st.tag_name = obj.get_string_member ("tag_name");
                if (obj.has_member ("tag_message")) st.tag_message = obj.get_string_member ("tag_message");
                if (obj.has_member ("keep_branch")) st.keep_branch = obj.get_boolean_member ("keep_branch");
                if (obj.has_member ("push_after")) st.push_after = obj.get_boolean_member ("push_after");
                if (obj.has_member ("steps")) {
                    var arr = obj.get_array_member ("steps");
                    for (uint i = 0; i < arr.get_length (); i++) {
                        st.steps.add (arr.get_string_element (i));
                    }
                }
                return st;
            } catch (GLib.Error e) {
                return null;
            }
        }

        public static void clear (RepositorySession session) {
            string? path = file_path_for (session);
            if (path != null && GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                GLib.FileUtils.unlink (path);
            }
        }
    }

    public enum GitFlowFinishStatus {
        COMPLETED,
        PAUSED_CONFLICTS,
        FAILED
    }

    public class GitFlowFinishResult : GLib.Object {
        public GitFlowFinishStatus status { get; construct; }
        public string message { get; construct; }

        public GitFlowFinishResult (GitFlowFinishStatus status, string message) {
            Object (status: status, message: message);
        }
    }

    /** Git-Flow operations built strictly atop `RepositoryOperations`. */
    public class GitFlowCommands : GLib.Object {

        public static GitFlowKind classify_branch (GitFlowConfig cfg, string branch_name, out string short_name) {
            if (cfg.prefix_feature != "" && branch_name.has_prefix (cfg.prefix_feature)
                && branch_name.length > cfg.prefix_feature.length) {
                short_name = branch_name.substring (cfg.prefix_feature.length);
                return GitFlowKind.FEATURE;
            }
            if (cfg.prefix_release != "" && branch_name.has_prefix (cfg.prefix_release)
                && branch_name.length > cfg.prefix_release.length) {
                short_name = branch_name.substring (cfg.prefix_release.length);
                return GitFlowKind.RELEASE;
            }
            if (cfg.prefix_hotfix != "" && branch_name.has_prefix (cfg.prefix_hotfix)
                && branch_name.length > cfg.prefix_hotfix.length) {
                short_name = branch_name.substring (cfg.prefix_hotfix.length);
                return GitFlowKind.HOTFIX;
            }
            short_name = "";
            return GitFlowKind.NONE;
        }

        public static string? validate_start_name (
            RepositorySession session,
            GitFlowConfig cfg,
            GitFlowKind kind,
            string raw_short
        ) {
            string s = raw_short.strip ();
            if (s == "") {
                return "Name cannot be empty.";
            }
            string full = cfg.prefix_for (kind) + s;
            return RefNameRules.validate_unique_ref_name (
                session.refs, RefKind.LOCAL_BRANCH, "branch", "Branch", full
            );
        }

        public static async OpOutcome? start_branch (
            RepositorySession session,
            GitFlowConfig cfg,
            GitFlowKind kind,
            string short_name
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            string full = cfg.prefix_for (kind) + short_name.strip ();
            string base_br = (kind == GitFlowKind.HOTFIX) ? cfg.master_branch : cfg.develop_branch;
            return yield ops.create_branch (full, base_br, true);
        }

        public static GitFlowFinishState build_finish_state (
            GitFlowConfig cfg,
            GitFlowKind kind,
            string branch,
            string short_name,
            string tag_message,
            bool keep_branch,
            bool push_after
        ) {
            var st = new GitFlowFinishState () {
                kind = kind,
                branch = branch,
                short_name = short_name,
                master = cfg.master_branch,
                develop = cfg.develop_branch,
                tag_name = cfg.prefix_versiontag + short_name,
                tag_message = tag_message.strip () != ""
                    ? tag_message.strip ()
                    : "%s %s".printf (kind == GitFlowKind.HOTFIX ? "Hotfix" : "Release", cfg.prefix_versiontag + short_name),
                keep_branch = keep_branch,
                push_after = push_after
            };
            if (kind == GitFlowKind.FEATURE) {
                st.steps.add ("merge_develop");
            } else {
                st.steps.add ("merge_master");
                st.steps.add ("tag");
                st.steps.add ("merge_develop");
            }
            if (!keep_branch) {
                st.steps.add ("delete_branch");
            }
            if (push_after) {
                st.steps.add ("push");
            }
            return st;
        }

        public static GitFlowFinishState? read_paused_finish (RepositorySession session) {
            return GitFlowFinishState.load (session);
        }

        public static async void cancel_finish (RepositorySession session) {
            GitFlowFinishState.clear (session);
            yield session.refresh_now (RefreshScope.STATE);
        }

        public static async GitFlowFinishResult finish_branch (
            RepositorySession session,
            GitFlowFinishState state
        ) {
            state.save (session);
            yield session.refresh_now (RefreshScope.STATE);
            return yield run_steps (session, state);
        }

        public static async GitFlowFinishResult resume_finish (RepositorySession session) {
            var st = GitFlowFinishState.load (session);
            if (st == null || st.steps.size == 0) {
                GitFlowFinishState.clear (session);
                yield session.refresh_now (RefreshScope.STATE);
                return new GitFlowFinishResult (GitFlowFinishStatus.COMPLETED, "No pending git-flow steps.");
            }
            return yield run_steps (session, st);
        }

        public static async bool is_branch_merged_into (
            RepositorySession session,
            string branch,
            string target,
            GLib.Cancellable? c = null
        ) {
            if (branch == "" || target == "") {
                return false;
            }
            bool branch_exists = false;
            Oid? branch_oid = null;
            Oid? target_oid = null;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH) {
                        if (rf.short_name == branch) {
                            branch_exists = true;
                            branch_oid = rf.peeled;
                        } else if (rf.short_name == target) {
                            target_oid = rf.peeled;
                        }
                    }
                }
            }
            if (!branch_exists) {
                return false;
            }
            if (branch_oid != null && target_oid != null && Oid.equal (branch_oid, target_oid)) {
                return true;
            }
            var q = new LogQuery ();
            q.max_count = 1;
            q.revisions.add ("%s..%s".printf (target, branch));
            var sink = new BranchCheckSink ();
            try {
                yield session.backend.log (session.info, q, sink, c);
            } catch (GLib.Error e) {
                return false;
            }
            return sink.items.size == 0;
        }

        private class BranchCheckSink : GLib.Object, CommitSink {
            public Gee.ArrayList<Commit> items = new Gee.ArrayList<Commit> ();
            public void commits (Gee.List<Commit> batch) { items.add_all (batch); }
        }

        private static async GitFlowFinishResult run_steps (
            RepositorySession session,
            GitFlowFinishState st
        ) {
            var ops = session.operations;
            if (ops == null) {
                return new GitFlowFinishResult (GitFlowFinishStatus.FAILED, "Repository operations unavailable.");
            }
            if (session.operation.kind != RepoState.CLEAN) {
                return new GitFlowFinishResult (
                    GitFlowFinishStatus.PAUSED_CONFLICTS,
                    "Resolve and commit the current merge first, then continue finishing '%s'.".printf (st.branch)
                );
            }

            while (st.steps.size > 0) {
                string step = st.steps.get (0);
                if (step == "merge_master" || step == "merge_develop") {
                    string target = (step == "merge_master") ? st.master : st.develop;
                    bool already_merged = yield is_branch_merged_into (session, st.branch, target);
                    string? cur_br = session.head != null ? session.head.branch : null;
                    if (cur_br != target) {
                        if (SubmoduleCommands.is_recursive_switch_active (session)) {
                            var guard = yield SubmoduleCommands.plan_recursive_switch_guard (
                                session, new SwitchTarget.local (target)
                            );
                            if (guard.has_risk) {
                                return new GitFlowFinishResult (
                                    GitFlowFinishStatus.FAILED,
                                    _("Switching to '%s' would update submodules that have local work.\n\n%s\n\nCommit or branch that work inside the submodule, then resume the finish.").printf (
                                        target, guard.summary_body ()
                                    )
                                );
                            }
                        }
                        var sw = yield ops.switch_to (new SwitchTarget.local (target));
                        if (!sw.ok) {
                            return new GitFlowFinishResult (
                                GitFlowFinishStatus.FAILED,
                                sw.error != null ? sw.error.message : "Failed to switch to %s".printf (target)
                            );
                        }
                    }
                    if (already_merged) {
                        st.steps.remove_at (0);
                        st.save (session);
                        continue;
                    }
                    var req = new MergeRequest () {
                        target = st.branch,
                        mode = MergeMode.NO_FF,
                        message = "Merge branch '%s' into %s".printf (st.branch, target)
                    };
                    var m_out = yield ops.merge (req);
                    bool stopped_conflicts = (
                        session.operation.kind == RepoState.MERGING
                        || session.operation.kind == RepoState.SQUASH_MERGING
                        || session.operation.conflict_count > 0
                        || (m_out.error != null && m_out.error is GitError.CONFLICT)
                    );
                    if (stopped_conflicts) {
                        // Keep the merge step in the queue until `is_branch_merged_into` proves it was
                        // committed, so aborting the merge never advances into deleting or tagging.
                        st.save (session);
                        yield session.refresh_now (RefreshScope.STATE);
                        return new GitFlowFinishResult (
                            GitFlowFinishStatus.PAUSED_CONFLICTS,
                            "Merge into %s stopped with conflicts. Resolve conflicts and commit, then click Finish Remaining Steps.".printf (target)
                        );
                    }
                    if (!m_out.ok) {
                        return new GitFlowFinishResult (
                            GitFlowFinishStatus.FAILED,
                            m_out.error != null ? m_out.error.message : "Merge into %s failed".printf (target)
                        );
                    }
                    st.steps.remove_at (0);
                    st.save (session);
                } else if (step == "tag") {
                    var t_out = yield ops.create_tag (st.tag_name, st.master, st.tag_message);
                    if (!t_out.ok) {
                        return new GitFlowFinishResult (
                            GitFlowFinishStatus.FAILED,
                            t_out.error != null ? t_out.error.message : "Failed to create tag %s".printf (st.tag_name)
                        );
                    }
                    st.steps.remove_at (0);
                    st.save (session);
                } else if (step == "delete_branch") {
                    string merge_target = (st.kind == GitFlowKind.FEATURE) ? st.develop : st.master;
                    bool safe_merged = yield is_branch_merged_into (session, st.branch, merge_target, null);
                    if (safe_merged && st.kind != GitFlowKind.FEATURE && st.develop != "") {
                        safe_merged = yield is_branch_merged_into (session, st.branch, st.develop, null);
                    }
                    var d_out = yield ops.delete_branch (st.branch, safe_merged);
                    if (!d_out.ok) {
                        return new GitFlowFinishResult (
                            GitFlowFinishStatus.FAILED,
                            d_out.error != null ? d_out.error.message : "Failed to delete branch %s".printf (st.branch)
                        );
                    }
                    st.steps.remove_at (0);
                    st.save (session);
                } else if (step == "push") {
                    string remote = default_remote_name (session);
                    if (remote != "") {
                        if (st.kind != GitFlowKind.FEATURE) {
                            var pm = new PushRequest () {
                                remote = remote,
                                src_ref = "refs/heads/" + st.master,
                                dst_ref = "refs/heads/" + st.master
                            };
                            var pm_out = yield ops.push (pm);
                            if (!pm_out.ok) {
                                return new GitFlowFinishResult (
                                    GitFlowFinishStatus.FAILED,
                                    pm_out.error != null ? pm_out.error.message : "Failed to push %s".printf (st.master)
                                );
                            }
                        }
                        var pd = new PushRequest () {
                            remote = remote,
                            src_ref = "refs/heads/" + st.develop,
                            dst_ref = "refs/heads/" + st.develop
                        };
                        var pd_out = yield ops.push (pd);
                        if (!pd_out.ok) {
                            return new GitFlowFinishResult (
                                GitFlowFinishStatus.FAILED,
                                pd_out.error != null ? pd_out.error.message : "Failed to push %s".printf (st.develop)
                            );
                        }
                        if (st.kind != GitFlowKind.FEATURE && st.tag_name != "") {
                            var pt = new PushRequest () {
                                remote = remote,
                                src_ref = "refs/heads/" + st.master,
                                dst_ref = "refs/heads/" + st.master,
                                tags = true
                            };
                            var pt_out = yield ops.push (pt);
                            if (!pt_out.ok) {
                                return new GitFlowFinishResult (
                                    GitFlowFinishStatus.FAILED,
                                    pt_out.error != null ? pt_out.error.message : "Failed to push tags"
                                );
                            }
                        }
                    }
                    st.steps.remove_at (0);
                    st.save (session);
                } else {
                    st.steps.remove_at (0);
                    st.save (session);
                }
            }

            GitFlowFinishState.clear (session);
            yield session.refresh_now (RefreshScope.ALL);
            return new GitFlowFinishResult (
                GitFlowFinishStatus.COMPLETED,
                "Finished %s '%s'".printf (st.kind.to_str (), st.branch)
            );
        }

        private static string default_remote_name (RepositorySession session) {
            var rems = RemoteCommands.configured_remotes (session);
            if (rems.size > 0) {
                foreach (string r in rems) {
                    if (r == "origin") return "origin";
                }
                return rems.get (0);
            }
            return "";
        }
    }
}
