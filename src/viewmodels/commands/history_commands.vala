using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** Result of preflighting a Reset operation (dirty count, leaving commits, confirmation copy). */
    public class ResetPlan : GLib.Object {
        public bool blocked { get; construct; }
        public string? blocked_body { get; construct; default = null; }
        public bool needs_confirm { get; construct; }
        public string? confirm_title { get; construct; default = null; }
        public string? confirm_body { get; construct; default = null; }
        public string? summary_override { get; construct; default = null; }
        public int dirty_count { get; construct; default = 0; }
        public int leaving_count { get; construct; default = 0; }

        public ResetPlan.blocked_op (string body) {
            Object (blocked: true, blocked_body: body, needs_confirm: false);
        }

        public ResetPlan.ready (
            bool needs_confirm,
            string? confirm_title,
            string? confirm_body,
            string? summary_override,
            int dirty_count,
            int leaving_count
        ) {
            Object (
                blocked: false,
                needs_confirm: needs_confirm,
                confirm_title: confirm_title,
                confirm_body: confirm_body,
                summary_override: summary_override,
                dirty_count: dirty_count,
                leaving_count: leaving_count
            );
        }
    }

    /** Result of validating HEAD and merging its message with the user's draft before Undo Last Commit. */
    public class UndoCommitPlan : GLib.Object {
        public bool allowed { get; construct; }
        public string? refuse_title { get; construct; default = null; }
        public string? refuse_body { get; construct; default = null; }
        public Oid? parent_oid { get; construct; default = null; }
        public string combined_draft { get; construct; default = ""; }
        public string? summary { get; construct; default = null; }

        public UndoCommitPlan.refused (string title, string body) {
            Object (allowed: false, refuse_title: title, refuse_body: body);
        }

        public UndoCommitPlan.accepted (Oid parent_oid, string combined_draft, string? summary) {
            Object (
                allowed: true,
                parent_oid: parent_oid,
                combined_draft: combined_draft,
                summary: summary
            );
        }
    }

    /** Confirmation details for aborting an in-progress merge, rebase, cherry-pick, or revert. */
    public class AbortOperationPlan : GLib.Object {
        public string confirm_title { get; construct; }
        public string confirm_body { get; construct; }
        public string confirm_label { get; construct; }

        public AbortOperationPlan (string label) {
            Object (
                confirm_title: "%s?".printf (label),
                confirm_body: "Abort the in-progress operation and discard conflict changes, restoring the previous clean state.",
                confirm_label: label
            );
        }
    }

    /**
     * Headless decision and orchestration helpers for Reset, Undo Last Commit, Revert, Abort,
     * and loading commit messages for copy.
     */
    public class HistoryCommands : GLib.Object {

        public static bool parse_reset_target (string? raw, out ResetMode mode, out Oid? target) {
            mode = ResetMode.MIXED;
            target = null;
            if (raw == null) {
                return false;
            }
            string[] parts = raw.split ("|", 2);
            if (parts.length != 2) {
                return false;
            }
            switch (parts[0]) {
                case "soft": mode = ResetMode.SOFT; break;
                case "mixed": mode = ResetMode.MIXED; break;
                case "hard": mode = ResetMode.HARD; break;
                default: return false;
            }
            target = Oid.parse (parts[1]);
            return target != null;
        }

        public static int count_discardable_changes (StatusSnapshot? status) {
            if (status == null) {
                return 0;
            }
            int count = 0;
            foreach (var e in status.entries) {
                if (e.conflict != ConflictKind.NONE
                    || (e.index_status != FileStatus.UNMODIFIED && e.index_status != FileStatus.UNTRACKED)
                    || (e.worktree_status != FileStatus.UNMODIFIED && e.worktree_status != FileStatus.UNTRACKED)) {
                    count++;
                }
            }
            return count;
        }

        public static async int count_commits_leaving_branch (RepositorySession session, Oid target) {
            if (session.head == null || session.head.unborn || session.head.oid == null
                || Oid.equal (session.head.oid, target)) {
                return 0;
            }
            var q = new LogQuery ();
            q.revisions.add ("%s..HEAD".printf (target.hex));
            var sink = new CommitListSink ();
            try {
                yield session.backend.log (session.info, q, sink);
            } catch (GLib.Error e) {
                return 0;
            }
            return sink.items.size;
        }

        public static async ResetPlan plan_reset (
            RepositorySession session,
            Oid target,
            ResetMode mode,
            RepositoryStatusViewModel? status_vm = null,
            string? target_subject = null
        ) {
            if (status_vm != null && status_vm.in_abortable_state) {
                string label = status_vm.abort_label != "" ? status_vm.abort_label : "abort the operation";
                return new ResetPlan.blocked_op (
                    "An operation is in progress — run \"%s\" first before resetting.".printf (label)
                );
            }
            int leaving = yield count_commits_leaving_branch (session, target);
            string branch_desc = (session.head != null && !session.head.detached && session.head.branch != null)
                ? "branch '%s'".printf (session.head.branch)
                : "HEAD";
            if (mode == ResetMode.HARD) {
                int dirty = count_discardable_changes (session.status);
                string subj = (target_subject != null && target_subject != "") ? " (%s)".printf (target_subject) : "";
                string body = ("Hard reset %s to %s%s?\n\n" +
                    "• %d uncommitted %s will be discarded.\n" +
                    "• %d %s will leave %s (recoverable from Recyclable Commits until git gc).").printf (
                    branch_desc,
                    target.short_hex (),
                    subj,
                    dirty, dirty == 1 ? "change" : "changes",
                    leaving, leaving == 1 ? "commit" : "commits",
                    branch_desc
                );
                return new ResetPlan.ready (
                    true,
                    "Hard Reset to %s?".printf (target.short_hex ()),
                    body,
                    null,
                    dirty,
                    leaving
                );
            }
            string? summary_override = null;
            if (leaving > 0) {
                summary_override = "Reset to %s (%d %s left %s; see Recyclable Commits)".printf (
                    target.short_hex (),
                    leaving, leaving == 1 ? "commit" : "commits",
                    branch_desc
                );
            }
            return new ResetPlan.ready (false, null, null, summary_override, 0, leaving);
        }

        public static async OpOutcome? execute_reset (
            RepositorySession session,
            Oid target,
            ResetMode mode,
            string? summary_override = null
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.reset_with_summary (target, mode, summary_override);
        }

        public static async UndoCommitPlan prepare_undo_commit (
            RepositorySession session,
            string existing_draft
        ) {
            if (session.head == null || session.head.unborn || session.head.oid == null) {
                return new UndoCommitPlan.refused ("Cannot Undo Commit", "There is no commit to undo.");
            }
            CommitDetails? det = null;
            try {
                det = yield session.backend.commit_details (session.info, session.head.oid);
            } catch (GLib.Error e) {
                return new UndoCommitPlan.refused ("Cannot Undo Commit", e.message);
            }
            if (det.commit.parents.size == 0) {
                return new UndoCommitPlan.refused ("Cannot Undo Commit", "The root commit has no parent commit.");
            }
            if (det.commit.parents.size > 1) {
                return new UndoCommitPlan.refused (
                    "Cannot Undo Merge Commit",
                    "HEAD is a merge commit — undoing it would discard its second parent."
                );
            }
            Oid parent = det.commit.parents.get (0);
            string commit_msg = det.message.chomp ();
            string draft_trimmed = existing_draft.chomp ();
            bool had_existing_draft = (draft_trimmed != "" && commit_msg != "" && draft_trimmed != commit_msg);
            string combined_draft;
            if (had_existing_draft) {
                combined_draft = "%s\n\n%s".printf (commit_msg, draft_trimmed);
            } else if (commit_msg != "") {
                combined_draft = commit_msg;
            } else {
                combined_draft = draft_trimmed;
            }
            string? summary = null;
            if (had_existing_draft) {
                summary = "Undid %s — commit message prepended to draft in commit box".printf (
                    det.commit.oid.short_hex ()
                );
            } else if (commit_msg != "") {
                summary = "Undid %s — commit message placed in commit box".printf (
                    det.commit.oid.short_hex ()
                );
            }
            return new UndoCommitPlan.accepted (parent, combined_draft, summary);
        }

        public static async OpOutcome? execute_undo_commit (
            RepositorySession session,
            UndoCommitPlan plan,
            SettingsService? settings
        ) {
            var ops = session.operations;
            if (ops == null || !plan.allowed || plan.parent_oid == null) {
                return null;
            }
            var outcome = yield ops.reset_with_summary (plan.parent_oid, ResetMode.SOFT, plan.summary);
            if (outcome.ok && settings != null && plan.combined_draft != "") {
                settings.set_commit_draft (session.repo_key, plan.combined_draft);
            }
            return outcome;
        }

        public static AbortOperationPlan plan_abort_operation (RepositoryStatusViewModel? status_vm) {
            string label = (status_vm != null && status_vm.abort_label != "")
                ? status_vm.abort_label
                : "Abort Operation";
            return new AbortOperationPlan (label);
        }

        public static async OpOutcome? execute_abort_operation (RepositorySession session) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.abort_operation ();
        }

        public static async OpOutcome? revert_commit (RepositorySession session, Oid target) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.revert (target);
        }

        public static async string? load_commit_message (
            RepositorySession session,
            Oid oid,
            string? fallback_subject = null
        ) {
            try {
                var det = yield session.backend.commit_details (session.info, oid);
                return det.message.chomp ();
            } catch (GLib.Error e) {
                return fallback_subject;
            }
        }
    }
}
