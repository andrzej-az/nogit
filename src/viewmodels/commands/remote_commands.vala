using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum PushPlanKind {
        READY,
        NEEDS_CHOICE,
        DETACHED_HEAD,
        NOTHING_TO_PUSH
    }

    public enum PushTagMode {
        FOLLOW_TAGS,
        NONE,
        ALL_TAGS
    }

    public enum PullPlanKind {
        READY,
        DETACHED_HEAD,
        NO_UPSTREAM
    }

    public class PullPlan : GLib.Object {
        public PullPlanKind kind { get; set; default = PullPlanKind.READY; }
        public string? remote { get; set; default = null; }
        public string? remote_branch { get; set; default = null; }
        public PullMode mode { get; set; default = PullMode.MERGE; }
        public bool autostash { get; set; default = false; }
        public bool recurse_submodules { get; set; default = false; }
        public bool needs_autostash_confirm { get; set; default = false; }
        public string? message { get; set; default = null; }

        public PullRequest to_request (bool? autostash_override = null, PullMode? mode_override = null) {
            return new PullRequest () {
                remote = remote ?? "origin",
                branch = remote_branch ?? "",
                mode = mode_override ?? mode,
                autostash = autostash_override ?? autostash,
                recurse_submodules = recurse_submodules
            };
        }
    }

    public class PushPlan : GLib.Object {
        public PushPlanKind kind { get; set; default = PushPlanKind.READY; }
        public string? remote { get; set; default = null; }
        public string? local_branch { get; set; default = null; }
        public string? remote_branch { get; set; default = null; }
        public bool set_upstream { get; set; default = false; }
        public bool has_upstream { get; set; default = false; }
        public int ahead_count { get; set; default = 0; }
        public string? message { get; set; default = null; }

        public PushRequest to_request (
            PushTagMode tag_mode = PushTagMode.NONE,
            string? force_with_lease_oid = null
        ) {
            var req = new PushRequest () {
                remote = remote ?? "origin",
                src_ref = (local_branch != null && local_branch != "")
                    ? "refs/heads/" + local_branch
                    : "HEAD",
                dst_ref = (remote_branch != null && remote_branch != "")
                    ? "refs/heads/" + remote_branch
                    : null,
                set_upstream = set_upstream,
                follow_tags = (tag_mode == PushTagMode.FOLLOW_TAGS),
                tags = (tag_mode == PushTagMode.ALL_TAGS)
            };
            if (force_with_lease_oid != null) {
                req.force_with_lease_oid = force_with_lease_oid;
            }
            return req;
        }
    }

    public class DroppedCommitsInfo : GLib.Object {
        public int total_count { get; set; default = 0; }
        public string? lease_oid { get; set; default = null; }
        public Gee.List<string> lines { get; private set; default = new Gee.ArrayList<string> (); }

        public string format_confirmation (string remote, string remote_branch) {
            if (total_count <= 0) {
                return "Force-pushing (with lease) to %s/%s replaces the remote branch tip if it still matches your last fetch.".printf (
                    remote, remote_branch
                );
            }
            var sb = new GLib.StringBuilder ();
            sb.append_printf (
                "Force-pushing will drop %d %s from %s/%s:\n\n",
                total_count,
                total_count == 1 ? "commit" : "commits",
                remote,
                remote_branch
            );
            foreach (string line in lines) {
                sb.append_printf ("• %s\n", line);
            }
            if (total_count > lines.size) {
                sb.append_printf ("… and %d more", total_count - lines.size);
            }
            return sb.str.strip ();
        }
    }

    private class CommitCollectSink : GLib.Object, CommitSink {
        public Gee.ArrayList<Commit> items = new Gee.ArrayList<Commit> ();
        public int count { get { return items.size; } }

        public void commits (Gee.List<Commit> batch) {
            items.add_all (batch);
        }
    }

    /**
     * Pure decision logic and execution helpers for remote commands (fetch, push, pull, sync,
     * failure explanations). No GTK.
     */
    public class RemoteCommands : GLib.Object {

        public static Gee.List<string> configured_remotes (RepositorySession session) {
            var remotes = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            if (session.config != null) {
                foreach (var e in session.config.entries) {
                    if (e.key.has_prefix ("remote.") && e.key.has_suffix (".url")
                        && e.value != null && e.value.strip () != "") {
                        string rname = e.key.substring ("remote.".length,
                            e.key.length - "remote.".length - ".url".length);
                        if (rname != "" && seen.add (rname)) {
                            remotes.add (rname);
                        }
                    }
                }
            }
            return remotes;
        }

        public static string? current_branch_remote (RepositorySession session) {
            if (session.head == null || session.head.detached || session.head.branch == null) {
                return null;
            }
            string branch = session.head.branch;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH && rf.is_head && rf.upstream != null) {
                        string up = rf.upstream.upstream_ref;
                        if (up.has_prefix ("refs/remotes/")) {
                            string rest = up.substring ("refs/remotes/".length);
                            int slash = rest.index_of_char ('/');
                            if (slash > 0) {
                                return rest.substring (0, slash);
                            }
                        }
                    }
                }
            }
            if (session.config != null) {
                string? cfg_r = session.config.get_string ("branch.%s.remote".printf (branch));
                if (cfg_r != null && cfg_r.strip () != "") {
                    return cfg_r.strip ();
                }
            }
            return null;
        }

        /** Remote to fetch for toolbar `repo.fetch`: current branch's remote, else null (--all). */
        public static string? default_fetch_remote (RepositorySession session) {
            return current_branch_remote (session);
        }

        public static string summarize_fetch (
            Gee.List<Ref>? before,
            Gee.List<Ref>? after,
            string? remote
        ) {
            return RemoteSummaries.summarize_fetch (before, after, remote);
        }

        public static bool should_recurse_submodules (RepositorySession session, bool is_pull = false) {
            if (session.config == null) {
                return false;
            }
            string? rec = session.config.get_string ("submodule.recurse");
            if (rec != null && (rec.ascii_down () == "true" || rec == "1")) {
                return true;
            }
            if (!is_pull) {
                string? fr = session.config.get_string ("fetch.recurseSubmodules");
                if (fr != null) {
                    string low = fr.ascii_down ();
                    if (low == "true" || low == "1" || low == "on-demand") {
                        return true;
                    }
                }
            }
            return false;
        }

        public static async OpOutcome? fetch (
            RepositorySession session,
            string? remote = null,
            bool prune = false,
            bool tags = false
        ) {
            return yield fetch_with_options (session, remote, prune, tags, null);
        }

        public static async OpOutcome? fetch_with_options (
            RepositorySession session,
            string? remote = null,
            bool prune = false,
            bool tags = false,
            bool? recurse_submodules_override = null
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            string? target = (remote != null && remote.strip () != "")
                ? remote.strip ()
                : default_fetch_remote (session);
            var req = new FetchRequest () {
                remote = target,
                prune = prune,
                tags = tags,
                recurse_submodules = recurse_submodules_override ?? should_recurse_submodules (session, false)
            };
            return yield ops.fetch (req);
        }

        public static string? remote_tracking_oid (
            RepositorySession session,
            string remote,
            string remote_branch
        ) {
            if (session.refs == null) {
                return null;
            }
            string target = "refs/remotes/%s/%s".printf (remote, remote_branch);
            foreach (var rf in session.refs) {
                if (rf.kind == RefKind.REMOTE_BRANCH && rf.symref_target == null && rf.full_name == target) {
                    return rf.peeled.hex;
                }
            }
            return null;
        }

        /** Splits `"refs/remotes/<remote>/<branch>"` or `"<remote>/<branch>"` using configured remote names first. */
        public static bool split_remote_branch (
            RepositorySession session,
            string ref_or_short,
            out string remote,
            out string branch
        ) {
            remote = "";
            branch = "";
            string rest = ref_or_short.has_prefix ("refs/remotes/")
                ? ref_or_short.substring ("refs/remotes/".length)
                : ref_or_short;
            string? best_remote = null;
            foreach (string r in configured_remotes (session)) {
                if (rest.has_prefix (r + "/") && (best_remote == null || r.length > best_remote.length)) {
                    best_remote = r;
                }
            }
            if (best_remote != null && rest.length > best_remote.length + 1) {
                remote = best_remote;
                branch = rest.substring (best_remote.length + 1);
                return true;
            }
            int slash = rest.index_of_char ('/');
            if (slash > 0 && slash < rest.length - 1) {
                remote = rest.substring (0, slash);
                branch = rest.substring (slash + 1);
                return true;
            }
            return false;
        }

        public static PushPlan plan_push (
            RepositorySession session,
            string? remote_override = null,
            string? remote_branch_override = null,
            bool? set_upstream_override = null
        ) {
            var plan = new PushPlan ();
            if (session.head == null || session.head.detached || session.head.unborn || session.head.branch == null) {
                plan.kind = PushPlanKind.DETACHED_HEAD;
                plan.message = _("Create a branch first");
                return plan;
            }

            string branch = session.head.branch;
            Ref? local_ref = null;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH && (rf.is_head || rf.short_name == branch)) {
                        local_ref = rf;
                        break;
                    }
                }
            }

            string? up_remote = null;
            string? up_branch = null;
            if (local_ref != null && local_ref.upstream != null) {
                string r_part;
                string b_part;
                if (split_remote_branch (session, local_ref.upstream.upstream_ref, out r_part, out b_part)) {
                    up_remote = r_part;
                    up_branch = b_part;
                }
            }

            bool has_override = (remote_override != null && remote_override.strip () != "")
                || (remote_branch_override != null && remote_branch_override.strip () != "");

            if (up_remote != null && up_branch != null && !has_override) {
                plan.remote = up_remote;
                plan.local_branch = branch;
                plan.remote_branch = up_branch;
                if (local_ref.upstream.gone) {
                    // Upstream ref was deleted on the remote: treat as needing push + `-u` to recreate it.
                    plan.has_upstream = false;
                    plan.set_upstream = (set_upstream_override != null) ? set_upstream_override : true;
                    plan.ahead_count = -1;
                    plan.kind = PushPlanKind.READY;
                    return plan;
                }
                plan.has_upstream = true;
                plan.set_upstream = false;
                plan.ahead_count = local_ref.upstream.ahead;
                if (plan.ahead_count == 0) {
                    plan.kind = PushPlanKind.NOTHING_TO_PUSH;
                    plan.message = _("Nothing to push");
                } else {
                    plan.kind = PushPlanKind.READY;
                }
                return plan;
            }

            var remotes = configured_remotes (session);
            string? chosen_remote = (remote_override != null && remote_override.strip () != "")
                ? remote_override.strip ()
                : null;
            if (chosen_remote == null && session.config != null) {
                string? pr = session.config.get_string ("branch.%s.pushRemote".printf (branch));
                if (pr != null && pr.strip () != "") {
                    chosen_remote = pr.strip ();
                } else {
                    string? pd = session.config.get_string ("remote.pushDefault");
                    if (pd != null && pd.strip () != "") {
                        chosen_remote = pd.strip ();
                    }
                }
            }
            if (chosen_remote == null && remotes.size == 1) {
                chosen_remote = remotes.get (0);
            }

            string dst_branch = (remote_branch_override != null && remote_branch_override.strip () != "")
                ? remote_branch_override.strip ()
                : (up_branch ?? branch);

            plan.local_branch = branch;
            plan.remote_branch = dst_branch;
            plan.has_upstream = (up_remote != null);
            plan.set_upstream = (set_upstream_override != null) ? set_upstream_override : !plan.has_upstream;
            plan.ahead_count = (local_ref != null && local_ref.upstream != null) ? local_ref.upstream.ahead : -1;

            if (chosen_remote == null) {
                if (remotes.size == 0) {
                    plan.kind = PushPlanKind.NOTHING_TO_PUSH;
                    plan.message = _("No remotes configured");
                } else {
                    plan.kind = PushPlanKind.NEEDS_CHOICE;
                    plan.message = _("Choose a remote and branch to push");
                }
                return plan;
            }

            plan.remote = chosen_remote;
            plan.kind = PushPlanKind.READY;
            return plan;
        }

        public static async int count_commits_between (
            RepositorySession session,
            string? exclude_ref,
            string include_ref
        ) {
            if (exclude_ref == null || exclude_ref == "") {
                return -1;
            }
            var sink = new CommitCollectSink ();
            var q = new LogQuery ();
            q.revisions.add ("%s..%s".printf (exclude_ref, include_ref));
            try {
                yield session.backend.log (session.info, q, sink, null);
                return sink.count;
            } catch (GLib.Error e) {
                return -1;
            }
        }

        public static async DroppedCommitsInfo commits_dropped_by_force_push (
            RepositorySession session,
            string remote,
            string remote_branch,
            string? local_branch = null
        ) {
            var info = new DroppedCommitsInfo ();
            string? oid = remote_tracking_oid (session, remote, remote_branch);
            if (oid == null || oid == "") {
                return info;
            }
            info.lease_oid = oid;
            string src_ref = (local_branch != null && local_branch != "")
                ? "refs/heads/" + local_branch
                : "HEAD";
            var sink = new CommitCollectSink ();
            var q = new LogQuery ();
            q.revisions.add ("%s..%s".printf (src_ref, oid));
            try {
                yield session.backend.log (session.info, q, sink, null);
            } catch (GLib.Error e) {
                return info;
            }
            info.total_count = sink.items.size;
            int limit = int.min (10, sink.items.size);
            for (int i = 0; i < limit; i++) {
                var cm = sink.items.get (i);
                info.lines.add ("%s %s".printf (cm.oid.short_hex (), cm.subject));
            }
            return info;
        }

        public static async Gee.List<string> check_unpushed_submodule_pointers (
            RepositorySession session,
            GLib.Cancellable? c = null
        ) {
            var res = new Gee.ArrayList<string> ();
            if (session.submodules == null || session.submodules.size == 0) {
                return res;
            }
            try {
                var items = yield session.backend.unpushed_submodule_pointers (session.info, c);
                res.add_all (items);
            } catch (GLib.Error e) {
                GLib.debug ("unpushed submodule pointer check skipped: %s", e.message);
            }
            return res;
        }

        public static async OpOutcome? execute_push (
            RepositorySession session,
            PushPlan plan,
            PushTagMode tag_mode = PushTagMode.NONE,
            string? force_with_lease_oid = null,
            string? context_note = null
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            int commit_count = plan.ahead_count;
            if (commit_count < 0 && plan.remote != null && plan.remote_branch != null && plan.local_branch != null) {
                string tracking = "refs/remotes/%s/%s".printf (plan.remote, plan.remote_branch);
                if (remote_tracking_oid (session, plan.remote, plan.remote_branch) != null) {
                    commit_count = yield count_commits_between (session, tracking, "refs/heads/" + plan.local_branch);
                }
            }
            var req = plan.to_request (tag_mode, force_with_lease_oid);
            return yield ops.push (req, null, false, commit_count, context_note);
        }

        public static async OpOutcome? push_tag (
            RepositorySession session,
            string remote,
            string tag_name
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            var req = new PushRequest () {
                remote = remote,
                src_ref = "refs/tags/" + tag_name,
                dst_ref = "refs/tags/" + tag_name
            };
            return yield ops.push (req);
        }

        public static async OpOutcome? delete_remote_branch (
            RepositorySession session,
            string remote,
            string branch_name
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.push_delete (remote, "refs/heads/" + branch_name);
        }

        public static async OpOutcome? delete_remote_tag (
            RepositorySession session,
            string remote,
            string tag_name
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.push_delete (remote, "refs/tags/" + tag_name);
        }

        public static string format_push_summary (
            PushResult? result,
            string remote,
            int commit_count = -1
        ) {
            return RemoteSummaries.summarize_push (result, remote, commit_count);
        }

        public static bool has_uncommitted_changes (RepositorySession session) {
            if (session.status == null) {
                return false;
            }
            foreach (var e in session.status.entries) {
                bool staged = (e.index_status != FileStatus.UNMODIFIED && e.index_status != FileStatus.UNTRACKED);
                bool dirty = (e.worktree_status != FileStatus.UNMODIFIED && e.worktree_status != FileStatus.UNTRACKED);
                if (staged || dirty || e.conflict != ConflictKind.NONE) {
                    return true;
                }
            }
            return false;
        }

        private static PullMode resolve_pull_mode (
            RepositorySession session,
            string branch,
            SettingsService? settings
        ) {
            var cfg = session.config;
            if (cfg != null) {
                string? br_rebase = cfg.get_string ("branch.%s.rebase".printf (branch));
                if (br_rebase != null && br_rebase.strip () != "") {
                    string low = br_rebase.strip ().ascii_down ();
                    if (low == "true" || low == "yes" || low == "1" || low == "merges" || low == "interactive") {
                        return PullMode.REBASE;
                    }
                    if (low == "false" || low == "no" || low == "0") {
                        string? ff_val = cfg.get_string ("pull.ff");
                        if (ff_val != null && ff_val.strip ().ascii_down () == "only") {
                            return PullMode.FF_ONLY;
                        }
                        return PullMode.MERGE;
                    }
                }
                string? pull_rebase = cfg.get_string ("pull.rebase");
                if (pull_rebase != null && pull_rebase.strip () != "") {
                    string low = pull_rebase.strip ().ascii_down ();
                    if (low == "true" || low == "yes" || low == "1" || low == "merges" || low == "interactive") {
                        return PullMode.REBASE;
                    }
                }
                string? pull_ff = cfg.get_string ("pull.ff");
                if (pull_ff != null && pull_ff.strip ().ascii_down () == "only") {
                    return PullMode.FF_ONLY;
                }
            }
            if (settings != null) {
                switch (settings.pull_strategy) {
                    case PullStrategy.REBASE: return PullMode.REBASE;
                    case PullStrategy.FF_ONLY: return PullMode.FF_ONLY;
                    default: return PullMode.MERGE;
                }
            }
            return PullMode.MERGE;
        }

        private static bool resolve_autostash (RepositorySession session, PullMode mode) {
            if (session.config == null) {
                return false;
            }
            if (mode == PullMode.REBASE) {
                return session.config.get_bool ("rebase.autoStash", false);
            }
            return session.config.get_bool ("merge.autoStash", false);
        }

        public static PullPlan plan_pull (
            RepositorySession session,
            SettingsService? settings = null,
            string? remote_override = null,
            string? branch_override = null,
            PullMode? mode_override = null,
            bool? autostash_override = null,
            bool? recurse_submodules_override = null
        ) {
            var plan = new PullPlan ();
            plan.recurse_submodules = recurse_submodules_override ?? should_recurse_submodules (session, true);
            if (session.head == null || session.head.detached || session.head.unborn || session.head.branch == null) {
                plan.kind = PullPlanKind.DETACHED_HEAD;
                plan.message = _("Create a branch first");
                return plan;
            }
            string branch = session.head.branch;
            string? rname = (remote_override != null && remote_override.strip () != "")
                ? remote_override.strip ()
                : null;
            string? rbranch = (branch_override != null && branch_override.strip () != "")
                ? branch_override.strip ()
                : null;

            if (rname == null || rbranch == null) {
                if (session.refs != null) {
                    foreach (var rf in session.refs) {
                        if (rf.kind == RefKind.LOCAL_BRANCH && (rf.is_head || rf.short_name == branch)
                            && rf.upstream != null) {
                            string up_r;
                            string up_b;
                            if (split_remote_branch (session, rf.upstream.upstream_ref, out up_r, out up_b)) {
                                rname = rname ?? up_r;
                                rbranch = rbranch ?? up_b;
                            }
                            break;
                        }
                    }
                }
                if ((rname == null || rbranch == null) && session.config != null) {
                    string? cfg_r = session.config.get_string ("branch.%s.remote".printf (branch));
                    string? cfg_m = session.config.get_string ("branch.%s.merge".printf (branch));
                    if (cfg_r != null && cfg_r.strip () != "" && cfg_m != null && cfg_m.strip () != "") {
                        rname = rname ?? cfg_r.strip ();
                        string merge_ref = cfg_m.strip ();
                        if (merge_ref.has_prefix ("refs/heads/")) {
                            merge_ref = merge_ref.substring ("refs/heads/".length);
                        }
                        rbranch = rbranch ?? merge_ref;
                    }
                }
            }

            if (rname == null || rbranch == null || rname == "" || rbranch == "") {
                plan.kind = PullPlanKind.NO_UPSTREAM;
                plan.message = _("%s has no upstream branch.").printf (branch);
                return plan;
            }

            PullMode mode = mode_override ?? resolve_pull_mode (session, branch, settings);
            bool autostash = autostash_override ?? resolve_autostash (session, mode);
            plan.kind = PullPlanKind.READY;
            plan.remote = rname;
            plan.remote_branch = rbranch;
            plan.mode = mode;
            plan.autostash = autostash;
            plan.recurse_submodules = recurse_submodules_override ?? should_recurse_submodules (session, true);
            plan.needs_autostash_confirm = (!autostash && has_uncommitted_changes (session));
            return plan;
        }

        public static async OpOutcome? sync (
            RepositorySession session,
            SettingsService? settings = null,
            bool suppress_not_ff = false
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            var pull_plan = plan_pull (session, settings);
            if (pull_plan.kind != PullPlanKind.READY) {
                GLib.Error err;
                if (pull_plan.kind == PullPlanKind.NO_UPSTREAM) {
                    err = new GitError.NO_UPSTREAM ("%s", pull_plan.message ?? "No upstream branch");
                } else {
                    err = new GitError.FAILED ("%s", pull_plan.message ?? "Cannot sync");
                }
                return new OpOutcome (OpOutcomeKind.FAILED, "Sync", OpStatus.OK, err);
            }
            var before_recorded = SubmoduleCommands.snapshot_recorded_oids (session);
            var pull_out = yield ops.pull (pull_plan.to_request (), false, suppress_not_ff);
            if (!pull_out.ok || pull_out.status == OpStatus.CONFLICTS) {
                return pull_out;
            }
            if (pull_plan.recurse_submodules) {
                var sub_out = yield SubmoduleCommands.update_after_pull_unattended (session, before_recorded);
                if (sub_out != null && !sub_out.ok) {
                    return sub_out;
                }
            }
            var push_plan = plan_push (session);
            if (push_plan.kind != PushPlanKind.READY) {
                return pull_out;
            }
            return yield execute_push (session, push_plan, PushTagMode.FOLLOW_TAGS, null, null);
        }

        public static RemoteFailureExplanation? explain_failure (
            OpOutcome outcome,
            RepositorySession? session = null
        ) {
            if (outcome.error == null) {
                return null;
            }
            GLib.Error err = outcome.error;
            string raw = err.message ?? "Operation failed";
            string lower = raw.ascii_down ();
            string title = _("%s Failed").printf (outcome.title);
            string remote = resolve_remote_name (outcome, session);

            if (err is GitError.AUTH_FAILED) {
                string host = resolve_host (outcome, session, raw, remote);
                var expl = new RemoteFailureExplanation (
                    title,
                    "Authentication to %s failed.".printf (host)
                );
                expl.add_action (RemoteErrorActionKind.TRY_AGAIN, "Try Again");
                return expl;
            }

            if (err is GitError.HOST_KEY) {
                string host = resolve_host (outcome, session, raw, remote);
                bool changed = ("identification has changed" in lower)
                    || ("offending" in lower)
                    || ("add correct host key" in lower)
                    || ("key changed" in lower);
                string msg = changed
                    ? ("The SSH host key for %s has changed.\n\n"
                       + "Review and update ~/.ssh/known_hosts manually if this change is expected.").printf (host)
                    : "The SSH host key for %s isn't trusted.".printf (host);
                return new RemoteFailureExplanation (title, msg);
            }

            if (err is GitError.REJECTED_NON_FF) {
                string branch = resolve_branch_name (outcome, session);
                string target = "%s/%s".printf (remote, branch);
                bool stale_lease = outcome.force_with_lease_used || ("stale info" in lower);
                if (stale_lease) {
                    var expl = new RemoteFailureExplanation (
                        title,
                        "%s has new commits since your last fetch (--force-with-lease refused to overwrite them).".printf (target)
                    );
                    expl.add_action (RemoteErrorActionKind.FETCH, "Fetch");
                    return expl;
                }
                var expl = new RemoteFailureExplanation (
                    title,
                    "%s has commits you don't have.".printf (target)
                );
                expl.add_action (RemoteErrorActionKind.PULL_AND_PUSH, "Pull and Push");
                expl.add_action (RemoteErrorActionKind.FORCE_PUSH, "Force Push…", true);
                return expl;
            }

            if (err is GitError.REMOTE_REJECTED) {
                string reason = extract_remote_reject_reason (raw, outcome);
                string msg = (reason != "")
                    ? "%s rejected the push: %s".printf (remote, reason)
                    : "%s rejected the push.".printf (remote);
                var expl = new RemoteFailureExplanation (title, msg);
                if (outcome.server_messages != null && outcome.server_messages.size > 0) {
                    expl.details_note = string.joinv ("\n", outcome.server_messages.to_array ());
                }
                return expl;
            }

            if (err is GitError.NETWORK) {
                string host = resolve_host (outcome, session, raw, remote);
                string reason = extract_network_reason (raw);
                string msg = (reason != "")
                    ? "Can't reach %s: %s".printf (host, reason)
                    : "Can't reach %s.".printf (host);
                var expl = new RemoteFailureExplanation (title, msg);
                expl.add_action (RemoteErrorActionKind.RETRY, "Retry");
                return expl;
            }

            if (err is GitError.REMOTE_NOT_FOUND) {
                string raw_url = resolve_remote_url (outcome, session, raw) ?? remote;
                string safe_url = RefNameRules.redact_url (raw_url);
                var expl = new RemoteFailureExplanation (
                    title,
                    "Repository not found at %s (or no access).".printf (safe_url)
                );
                expl.add_action (RemoteErrorActionKind.EDIT_REMOTE, "Edit Remote…");
                return expl;
            }

            if (err is GitError.NO_UPSTREAM) {
                string branch = resolve_branch_name (outcome, session);
                var expl = new RemoteFailureExplanation (
                    title,
                    "%s has no upstream branch.".printf (branch)
                );
                expl.add_action (RemoteErrorActionKind.PUSH_SET_UPSTREAM, "Push and Set Upstream");
                return expl;
            }

            return null;
        }

        public static string? host_from_url (string? url) {
            if (url == null) {
                return null;
            }
            string u = url.strip ();
            if (u == "") {
                return null;
            }
            int scheme = u.index_of ("://");
            if (scheme >= 0) {
                if (u.ascii_down ().has_prefix ("file://")) {
                    return null;
                }
                string after = u.substring (scheme + 3);
                int slash = after.index_of_char ('/');
                if (slash >= 0) {
                    after = after.substring (0, slash);
                }
                int at = after.last_index_of_char ('@');
                if (at >= 0) {
                    after = after.substring (at + 1);
                }
                if (after.has_prefix ("[")) {
                    int end_b = after.index_of_char (']');
                    if (end_b > 1) {
                        return after.substring (1, end_b - 1);
                    }
                }
                int colon = after.last_index_of_char (':');
                if (colon > 0) {
                    after = after.substring (0, colon);
                }
                return (after != "") ? after : null;
            }
            if (!u.has_prefix ("/") && !u.has_prefix ("~") && !u.has_prefix (".")) {
                int colon = u.index_of_char (':');
                if (colon > 0) {
                    string host_part = u.substring (0, colon);
                    int at = host_part.last_index_of_char ('@');
                    if (at >= 0) {
                        host_part = host_part.substring (at + 1);
                    }
                    return (host_part != "") ? host_part : null;
                }
            }
            return null;
        }

        private static string resolve_remote_name (OpOutcome outcome, RepositorySession? session) {
            if (outcome.remote_name != null && outcome.remote_name.strip () != "") {
                return outcome.remote_name.strip ();
            }
            if (session != null) {
                string? cur = current_branch_remote (session);
                if (cur != null && cur != "") {
                    return cur;
                }
                var all = configured_remotes (session);
                if (all.size > 0) {
                    return all.get (0);
                }
            }
            return "origin";
        }

        private static string resolve_branch_name (OpOutcome outcome, RepositorySession? session) {
            if (outcome.branch_name != null && outcome.branch_name.strip () != "") {
                return outcome.branch_name.strip ();
            }
            if (outcome.push_result != null) {
                var rej = outcome.push_result.first_rejected ();
                if (rej != null && rej.dst != "") {
                    return RemoteSummaries.short_ref_name (rej.dst);
                }
            }
            if (session != null && session.head != null && session.head.branch != null && session.head.branch != "") {
                return session.head.branch;
            }
            return "HEAD";
        }

        private static string? url_for_remote (RepositorySession? session, string remote) {
            if (session == null || session.config == null || remote == "") {
                return null;
            }
            string key = "remote.%s.url".printf (remote);
            foreach (var entry in session.config.entries) {
                if (entry.key == key && entry.value != null && entry.value.strip () != "") {
                    return entry.value.strip ();
                }
            }
            return null;
        }

        private static string? extract_url_from_message (string raw) {
            foreach (string quote_prefix in new string[] { "'https://", "'http://", "'ssh://", "'git://", "'file://" }) {
                int idx = raw.index_of (quote_prefix);
                if (idx >= 0) {
                    int end = raw.index_of_char ('\'', idx + 1);
                    if (end > idx + 1) {
                        string found = raw.substring (idx + 1, end - idx - 1);
                        if (found.has_suffix ("/") && found.length > 8) {
                            found = found.substring (0, found.length - 1);
                        }
                        return found;
                    }
                }
            }
            foreach (string scheme in new string[] { "https://", "http://", "ssh://", "git://" }) {
                int idx = raw.index_of (scheme);
                if (idx >= 0) {
                    int end = idx;
                    while (end < raw.length && !raw[end].isspace () && raw[end] != '\'' && raw[end] != '"') {
                        end++;
                    }
                    return raw.substring (idx, end - idx);
                }
            }
            return null;
        }

        private static string? resolve_remote_url (OpOutcome outcome, RepositorySession? session, string raw) {
            if (outcome.remote_url != null && outcome.remote_url.strip () != "") {
                return outcome.remote_url.strip ();
            }
            if (outcome.remote_name != null && outcome.remote_name.strip () != "") {
                string? cfg_url = url_for_remote (session, outcome.remote_name.strip ());
                if (cfg_url != null) {
                    return cfg_url;
                }
            }
            string? msg_url = extract_url_from_message (raw);
            if (msg_url != null) {
                return msg_url;
            }
            return url_for_remote (session, resolve_remote_name (outcome, session));
        }

        private static string resolve_host (
            OpOutcome outcome,
            RepositorySession? session,
            string raw,
            string fallback_remote
        ) {
            string? url = resolve_remote_url (outcome, session, raw);
            string? h = host_from_url (url);
            if (h != null && h != "") {
                return h;
            }
            foreach (string marker in new string[] {
                "Could not resolve host: ",
                "Could not resolve hostname ",
                "The authenticity of host '"
            }) {
                int idx = raw.index_of (marker);
                if (idx >= 0) {
                    int start = idx + marker.length;
                    int end = start;
                    while (end < raw.length && !raw[end].isspace () && raw[end] != '\'' && raw[end] != ':' && raw[end] != '(') {
                        end++;
                    }
                    if (end > start) {
                        return raw.substring (start, end - start);
                    }
                }
            }
            return fallback_remote;
        }

        private static string extract_remote_reject_reason (string raw, OpOutcome outcome) {
            if (outcome.push_result != null) {
                var rej = outcome.push_result.first_rejected ();
                if (rej != null && rej.reason != null && rej.reason.strip () != "") {
                    return rej.reason.strip ();
                }
            }
            if (outcome.server_messages != null) {
                foreach (string line in outcome.server_messages) {
                    string clean = strip_remote_prefix (line);
                    if (clean != "") {
                        return clean;
                    }
                }
            }
            foreach (string raw_line in raw.split ("\n")) {
                string t = raw_line.strip ();
                if (t.has_prefix ("remote:")) {
                    string clean = strip_remote_prefix (t);
                    if (clean != "") {
                        return clean;
                    }
                }
            }
            int open_p = raw.last_index_of_char ('(');
            int close_p = raw.last_index_of_char (')');
            if (open_p >= 0 && close_p > open_p + 1) {
                return raw.substring (open_p + 1, close_p - open_p - 1).strip ();
            }
            return ErrorMapper.summary_of (raw);
        }

        private static string strip_remote_prefix (string line) {
            string s = line.strip ();
            if (s.has_prefix ("remote:")) {
                s = s.substring ("remote:".length).strip ();
            }
            if (s.has_prefix ("error:")) {
                s = s.substring ("error:".length).strip ();
            }
            return s;
        }

        private static string extract_network_reason (string raw) {
            string line = raw.strip ();
            int nl = line.index_of_char ('\n');
            if (nl > 0) {
                line = line.substring (0, nl).strip ();
            }
            if (line.has_prefix ("fatal: ")) {
                line = line.substring ("fatal: ".length).strip ();
            } else if (line.has_prefix ("error: ")) {
                line = line.substring ("error: ".length).strip ();
            }
            if (line.has_prefix ("unable to access '")) {
                int close_q = line.index_of ("': ");
                if (close_q > 0) {
                    line = line.substring (close_q + 3).strip ();
                }
            }
            return line;
        }
    }

    public enum RemoteErrorActionKind {
        NONE,
        TRY_AGAIN,
        RETRY,
        PULL_AND_PUSH,
        FORCE_PUSH,
        FETCH,
        EDIT_REMOTE,
        PUSH_SET_UPSTREAM
    }

    public class RemoteErrorAction : GLib.Object {
        public RemoteErrorActionKind kind { get; construct; }
        public string label { get; construct; }
        public bool destructive { get; construct; default = false; }

        public RemoteErrorAction (RemoteErrorActionKind kind, string label, bool destructive = false) {
            Object (kind: kind, label: label, destructive: destructive);
        }
    }

    public class RemoteFailureExplanation : GLib.Object {
        public string title { get; construct; }
        public string message { get; construct; }
        public string? details_note { get; set; default = null; }
        public Gee.ArrayList<RemoteErrorAction> actions { get; private set; }

        public RemoteFailureExplanation (string title, string message, string? details_note = null) {
            Object (title: title, message: message);
            this.details_note = details_note;
            this.actions = new Gee.ArrayList<RemoteErrorAction> ();
        }

        public void add_action (RemoteErrorActionKind kind, string label, bool destructive = false) {
            actions.add (new RemoteErrorAction (kind, label, destructive));
        }
    }
}
