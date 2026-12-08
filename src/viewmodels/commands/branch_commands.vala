using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** Result status for a single step of {@link BranchCommands.try_delete_branch}. */
    public enum DeleteBranchStatus {
        DONE,
        BLOCKED,
        NEEDS_FORCE
    }

    /** Outcome returned to UI callers when deleting a local branch. */
    public class DeleteBranchStepResult : GLib.Object {
        public DeleteBranchStatus status { get; construct; }
        public string? prompt_title { get; construct; default = null; }
        public string? prompt_body { get; construct; default = null; }
        public OpOutcome? outcome { get; construct; default = null; }

        public DeleteBranchStepResult (
            DeleteBranchStatus status,
            string? prompt_title = null,
            string? prompt_body = null,
            OpOutcome? outcome = null
        ) {
            Object (
                status: status,
                prompt_title: prompt_title,
                prompt_body: prompt_body,
                outcome: outcome
            );
        }
    }

    /** Classification of switching to a remote branch with respect to local branches. */
    public enum RemoteSwitchKind {
        READY,
        TRACKING_EXISTS,
        NAME_COLLISION
    }

    /** Decision plan returned by {@link BranchCommands.prepare_remote_switch}. */
    public class RemoteSwitchPlan : GLib.Object {
        public RemoteSwitchKind kind { get; construct; }
        public string remote_short_name { get; construct; }
        public string default_local { get; construct; }

        public RemoteSwitchPlan (RemoteSwitchKind kind, string remote_short_name, string default_local) {
            Object (kind: kind, remote_short_name: remote_short_name, default_local: default_local);
        }
    }

    /** Result status of stashing local changes and retrying a switch/branch-create operation. */
    public enum StashRetryStatus {
        DONE,
        UNAVAILABLE,
        STASH_FAILED,
        RETRY_FAILED
    }

    /** Result returned to UI callers by {@link BranchCommands.stash_and_retry}. */
    public class StashRetryResult : GLib.Object {
        public StashRetryStatus status { get; construct; }
        public bool stash_saved { get; construct; }
        public string? alert_title { get; construct; default = null; }
        public string? alert_summary { get; construct; default = null; }
        public string? alert_detail { get; construct; default = null; }
        public OpOutcome? alert_outcome { get; construct; default = null; }

        public StashRetryResult (
            StashRetryStatus status,
            bool stash_saved = false,
            string? alert_title = null,
            string? alert_summary = null,
            string? alert_detail = null,
            OpOutcome? alert_outcome = null
        ) {
            Object (
                status: status,
                stash_saved: stash_saved,
                alert_title: alert_title,
                alert_summary: alert_summary,
                alert_detail: alert_detail,
                alert_outcome: alert_outcome
            );
        }
    }

    /**
     * Headless decision and orchestration logic for branch operations (switch, remote switch,
     * delete with force-delete fallback, stash-and-retry).
     */
    public class BranchCommands : GLib.Object {

        public const string STASH_BEFORE_SWITCH_MESSAGE = "Before switching";

        /** Checks whether {@link name} is the currently checked-out branch (blocked from deletion). */
        public static DeleteBranchStepResult? precheck_delete_branch (RepositorySession session, string name) {
            if (session.head != null && !session.head.detached && session.head.branch == name) {
                return new DeleteBranchStepResult (
                    DeleteBranchStatus.BLOCKED,
                    "Cannot Delete Branch",
                    "Branch '%s' is currently checked out.".printf (name)
                );
            }
            return null;
        }

        /**
         * Attempts to delete local branch {@link name}. When {@link force} is false and Git reports
         * the branch is unmerged, returns {@link DeleteBranchStatus.NEEDS_FORCE} with prompt copy
         * instead of surfacing an error.
         */
        public static async DeleteBranchStepResult try_delete_branch (
            RepositorySession session,
            string name,
            bool force = false
        ) {
            var ops = session.operations;
            if (ops == null) {
                return new DeleteBranchStepResult (DeleteBranchStatus.DONE);
            }
            if (!force) {
                var blocked = precheck_delete_branch (session, name);
                if (blocked != null) {
                    return blocked;
                }
            }
            var outcome = yield ops.delete_branch (name, force, !force);
            if (!force && !outcome.ok && outcome.error is GitError.NOT_FULLY_MERGED) {
                return new DeleteBranchStepResult (
                    DeleteBranchStatus.NEEDS_FORCE,
                    "Force Delete Unmerged Branch?",
                    "Branch '%s' is not fully merged.\n\nDeleting it may leave commits reachable only from the reflog. Force delete '%s'?".printf (
                        name, name
                    ),
                    outcome
                );
            }
            return new DeleteBranchStepResult (DeleteBranchStatus.DONE, null, null, outcome);
        }

        /** Inspects existing local branches and remotes to decide how switching a remote branch should proceed. */
        public static RemoteSwitchPlan prepare_remote_switch (
            RepositorySession session,
            BranchesPanelViewModel branches,
            string remote_short_name
        ) {
            Ref? remote_ref = null;
            Ref? existing_local = null;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.REMOTE_BRANCH
                        && (rf.short_name == remote_short_name || rf.full_name == remote_short_name)) {
                        remote_ref = rf;
                    }
                }
            }
            string default_local = (remote_ref != null)
                ? BranchesPanelViewModel.default_local_name_for_remote (remote_ref)
                : remote_short_name;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == default_local) {
                        existing_local = rf;
                        break;
                    }
                }
            }
            if (!branches.has_local_branch (default_local)) {
                return new RemoteSwitchPlan (RemoteSwitchKind.READY, remote_short_name, default_local);
            }
            bool tracks_this_remote = existing_local != null
                && existing_local.upstream != null
                && (existing_local.upstream.upstream_ref == ("refs/remotes/" + remote_short_name)
                    || (remote_ref != null && existing_local.upstream.upstream_ref == remote_ref.full_name));
            return new RemoteSwitchPlan (
                tracks_this_remote ? RemoteSwitchKind.TRACKING_EXISTS : RemoteSwitchKind.NAME_COLLISION,
                remote_short_name,
                default_local
            );
        }

        /** Switches to local branch {@link name} unless already checked out; returns null when no-op/unavailable. */
        public static async OpOutcome? switch_local_branch (RepositorySession session, string name) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            if (session.head != null && !session.head.detached && session.head.branch == name) {
                return null;
            }
            return yield ops.switch_to (new SwitchTarget.local (name), true);
        }

        public static async OpOutcome? rename_branch (RepositorySession session, string old_name, string new_name) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.rename_branch (old_name, new_name);
        }

        public static async OpOutcome? checkout_detached (RepositorySession session, Oid commit) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.switch_to (new SwitchTarget.detached (commit));
        }

        /** Stashes local changes and retries either {@link switch_target} or creating a branch. */
        public static async StashRetryResult stash_and_retry (
            RepositorySession session,
            bool include_untracked,
            SwitchTarget? switch_target,
            string? create_name = null,
            string? create_start = null
        ) {
            var ops = session.operations;
            if (ops == null) {
                return new StashRetryResult (StashRetryStatus.UNAVAILABLE);
            }
            Oid? stash_before = top_stash_oid (session);
            int stash_count_before = (session.stashes != null) ? session.stashes.size : 0;
            var st_out = yield ops.stash_push (STASH_BEFORE_SWITCH_MESSAGE, include_untracked, false, true);
            if (!st_out.ok && !(st_out.error is GitError.NOTHING_TO_COMMIT)) {
                string full_st = (st_out.error != null && st_out.error.message != null)
                    ? st_out.error.message
                    : "Saving stash failed";
                return new StashRetryResult (
                    StashRetryStatus.STASH_FAILED,
                    false,
                    "Saving stash Failed",
                    ErrorMapper.summary_of (full_st),
                    full_st,
                    st_out
                );
            }
            Oid? stash_after = top_stash_oid (session);
            int stash_count_after = (session.stashes != null) ? session.stashes.size : 0;
            bool stash_saved = (stash_count_after > stash_count_before)
                || (stash_after != null && (stash_before == null || !Oid.equal (stash_before, stash_after)));

            OpOutcome retry_out = (switch_target != null)
                ? yield ops.switch_to (switch_target, false, true)
                : yield ops.create_branch (create_name ?? "", create_start ?? "HEAD", true, false, true);
            if (!retry_out.ok) {
                string full_err = (retry_out.error != null && retry_out.error.message != null)
                    ? retry_out.error.message
                    : "Operation failed";
                string summary = ErrorMapper.summary_of (full_err);
                string alert_title = stash_saved
                    ? _("Switch Failed After Stash")
                    : (switch_target != null ? "Switching branch Failed" : "Creating branch Failed");
                string alert_summary = stash_saved
                    ? _("Your changes were stashed as '%s' (stash@{0}); the switch failed: %s").printf (
                        STASH_BEFORE_SWITCH_MESSAGE, summary
                    )
                    : summary;
                return new StashRetryResult (
                    StashRetryStatus.RETRY_FAILED,
                    stash_saved,
                    alert_title,
                    alert_summary,
                    full_err,
                    retry_out
                );
            }
            return new StashRetryResult (StashRetryStatus.DONE, stash_saved);
        }

        public static Oid? top_stash_oid (RepositorySession session) {
            if (session.stashes == null || session.stashes.size == 0) {
                return null;
            }
            return session.stashes.get (0).oid;
        }

        public static string format_bullet_paths (Gee.List<string> paths) {
            if (paths.size == 0) {
                return "";
            }
            var sb = new GLib.StringBuilder ("\n");
            int shown = 0;
            foreach (string p in paths) {
                if (shown >= 10) {
                    sb.append_printf ("\n… and %d more", paths.size - shown);
                    break;
                }
                sb.append_printf ("\n• %s", p);
                shown++;
            }
            return sb.str;
        }

        public static string format_inline_paths (Gee.List<string> paths) {
            var sb = new GLib.StringBuilder ();
            int shown = 0;
            foreach (string p in paths) {
                if (shown >= 5) {
                    sb.append_printf (", … (+%d more)", paths.size - shown);
                    break;
                }
                if (shown > 0) {
                    sb.append (", ");
                }
                sb.append (p);
                shown++;
            }
            return sb.str;
        }
    }
}
