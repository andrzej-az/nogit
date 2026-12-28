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
    /** What the checkout handoff dialog's buttons do, in their order (Cancel first). */
    public enum HandoffChoice {
        CANCEL,
        DETACHED,
        NEW_WINDOW,
        SWITCH,
        PRUNE_AND_SWITCH
    }

    /**
     * The checkout handoff (Task 7): `branch` is checked out in another worktree, so git
     * refuses to check it out here. The dialog offers that worktree instead (this window or a
     * new one), or the branch tip as a detached HEAD here. When that worktree's folder is gone
     * it offers to prune the stale entry and check the branch out here.
     */
    public class WorktreeHandoffPlan : GLib.Object {
        /** Under `suppressed-confirmations`: "Always switch without asking" (D6). */
        public const string SUPPRESS_ID = "worktree-handoff";

        public string branch { get; construct; }
        public WorktreeSummary worktree { get; construct; }
        /** The branch tip, for Check Out Detached Here (null if the ref is not loaded). */
        public Oid? tip { get; construct; }

        public WorktreeHandoffPlan (string branch, WorktreeSummary worktree, Oid? tip) {
            Object (branch: branch, worktree: worktree, tip: tip);
        }

        public bool folder_missing { get { return worktree.is_missing; } }

        public string title {
            owned get { return _("Branch Open in Another Worktree"); }
        }

        public string body {
            owned get {
                if (folder_missing) {
                    /* TRANSLATORS: %1$s is a branch, %2$s the folder of a worktree that was deleted, %3$s its path. */
                    return _("Branch '%1$s' is checked out in worktree %2$s, but its folder %3$s no longer exists.\n\nPrune the stale worktree entry to check the branch out here.")
                        .printf (branch, worktree.display_name, worktree.path);
                }
                /* TRANSLATORS: %1$s is a branch, %2$s a worktree folder name, %3$s its full path. */
                return _("Branch '%1$s' is checked out in worktree %2$s (%3$s). A branch can be open in only one worktree at a time.\n\nSwitch to that worktree, or check out the same commit here without a branch.")
                    .printf (branch, worktree.display_name, worktree.path);
            }
        }

        /** The buttons, Cancel first and the default last; {@link choices} gives what each does. */
        public string[] labels {
            owned get {
                string[] out_labels = { _("Cancel") };
                foreach (var c in choices ()) {
                    switch (c) {
                        case HandoffChoice.DETACHED:
                            out_labels += _("Check Out Detached Here");
                            break;
                        case HandoffChoice.NEW_WINDOW:
                            out_labels += _("Open in New Window");
                            break;
                        case HandoffChoice.SWITCH:
                            /* TRANSLATORS: %s is a worktree folder name. */
                            out_labels += _("Switch to %s").printf (worktree.display_name);
                            break;
                        case HandoffChoice.PRUNE_AND_SWITCH:
                            out_labels += _("Prune and Check Out Here");
                            break;
                        default:
                            break;
                    }
                }
                return out_labels;
            }
        }

        /** What buttons 1… do (button 0 is Cancel). */
        public HandoffChoice[] choices () {
            HandoffChoice[] c = {};
            if (tip != null) {
                c += HandoffChoice.DETACHED;
            }
            if (folder_missing) {
                c += HandoffChoice.PRUNE_AND_SWITCH;
            } else {
                c += HandoffChoice.NEW_WINDOW;
                c += HandoffChoice.SWITCH;
            }
            return c;
        }

        /** The "Always switch without asking" check; only for a worktree you can switch to. */
        public string? option_label {
            owned get { return folder_missing ? null : _("Always switch without asking"); }
        }

        /** What clicking button `index` means. */
        public HandoffChoice choice_at (int index) {
            var c = choices ();
            return (index >= 1 && index <= c.length) ? c[index - 1] : HandoffChoice.CANCEL;
        }

        public int default_index { get { return choices ().length; } }
    }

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
        /**
         * The handoff for checking out local branch `name`, or null when nothing stands in
         * the way: no other worktree has it (or this window's own worktree does).
         */
        public static WorktreeHandoffPlan? plan_handoff (RepositorySession session, string name) {
            var wt = session.worktrees.find_by_branch (name);
            if (wt == null || wt.is_current) {
                return null;
            }
            Oid? tip = null;
            if (session.refs != null) {
                foreach (var r in session.refs) {
                    if (r.kind == RefKind.LOCAL_BRANCH && r.short_name == name) {
                        tip = r.peeled;
                        break;
                    }
                }
            }
            return new WorktreeHandoffPlan (name, wt, tip);
        }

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
