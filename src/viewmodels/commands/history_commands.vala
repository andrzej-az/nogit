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

        public AbortOperationPlan (string label, string? title = null, string? body = null) {
            Object (
                confirm_title: title ?? "%s?".printf (label),
                confirm_body: body ?? "Abort the in-progress operation and discard conflict changes, restoring the previous clean state.",
                confirm_label: label
            );
        }
    }

    /** Confirmation details for skipping a commit in a rebase, cherry-pick, or revert sequence. */
    public class SkipOperationPlan : GLib.Object {
        public string confirm_title { get; construct; }
        public string confirm_body { get; construct; }
        public string confirm_label { get; construct; }

        public SkipOperationPlan (string title, string body) {
            Object (confirm_title: title, confirm_body: body, confirm_label: "Skip");
        }
    }

    /** Preflight plan for a Merge operation. */
    public class MergePlan : GLib.Object {
        public bool allowed { get; construct; }
        public string? refuse_title { get; construct; default = null; }
        public string? refuse_body { get; construct; default = null; }
        public string source { get; construct; default = ""; }
        public string target_branch { get; construct; default = "HEAD"; }
        public string default_message { get; construct; default = ""; }
        public MergeMode default_mode { get; construct; default = MergeMode.DEFAULT; }
        public int dirty_count { get; construct; default = 0; }
        public bool autostash_configured { get; construct; default = false; }

        public MergePlan.refused (string title, string body) {
            Object (allowed: false, refuse_title: title, refuse_body: body);
        }

        public MergePlan.ready (
            string source,
            string target_branch,
            string default_message,
            MergeMode default_mode,
            int dirty_count,
            bool autostash_configured
        ) {
            Object (
                allowed: true,
                source: source,
                target_branch: target_branch,
                default_message: default_message,
                default_mode: default_mode,
                dirty_count: dirty_count,
                autostash_configured: autostash_configured
            );
        }
    }

    /** Preflight plan for a Rebase operation. */
    public class RebasePlan : GLib.Object {
        public bool allowed { get; construct; }
        public string? refuse_title { get; construct; default = null; }
        public string? refuse_body { get; construct; default = null; }
        public string source { get; construct; default = ""; }
        public string current_branch { get; construct; default = ""; }
        public int dirty_count { get; construct; default = 0; }
        public bool autostash_configured { get; construct; default = false; }

        public RebasePlan.refused (string title, string body) {
            Object (allowed: false, refuse_title: title, refuse_body: body);
        }

        public RebasePlan.ready (
            string source,
            string current_branch,
            int dirty_count,
            bool autostash_configured
        ) {
            Object (
                allowed: true,
                source: source,
                current_branch: current_branch,
                dirty_count: dirty_count,
                autostash_configured: autostash_configured
            );
        }
    }

    /** Preflight plan for cherry-picking one or more commits (ordered oldest first). */
    public class CherryPickPlan : GLib.Object {
        public bool allowed { get; construct; }
        public string? refuse_title { get; construct; default = null; }
        public string? refuse_body { get; construct; default = null; }
        public Gee.ArrayList<Oid?> commits { get; private set; }
        public Gee.ArrayList<string> subjects { get; private set; }
        public bool needs_mainline { get; construct; default = false; }
        public Oid? merge_oid { get; private set; default = null; }
        public Gee.ArrayList<string> parent_subjects { get; private set; }
        public int dirty_count { get; construct; default = 0; }

        public CherryPickPlan.refused (string title, string body) {
            Object (allowed: false, refuse_title: title, refuse_body: body);
            commits = new Gee.ArrayList<Oid?> ();
            subjects = new Gee.ArrayList<string> ();
            parent_subjects = new Gee.ArrayList<string> ();
        }

        public CherryPickPlan.ready (
            Gee.ArrayList<Oid?> commits,
            Gee.ArrayList<string> subjects,
            bool needs_mainline,
            Oid? merge_oid,
            Gee.ArrayList<string> parent_subjects,
            int dirty_count
        ) {
            Object (
                allowed: true,
                needs_mainline: needs_mainline,
                dirty_count: dirty_count
            );
            this.commits = commits;
            this.subjects = subjects;
            this.merge_oid = merge_oid;
            this.parent_subjects = parent_subjects;
        }
    }

    /** Preflight plan for reverting one or more non-merge commits. */
    public class RevertPlan : GLib.Object {
        public bool allowed { get; construct; }
        public string? refuse_title { get; construct; default = null; }
        public string? refuse_body { get; construct; default = null; }
        public Gee.ArrayList<Oid?> commits { get; private set; }
        public int dirty_count { get; construct; default = 0; }

        public RevertPlan.refused (string title, string body) {
            Object (allowed: false, refuse_title: title, refuse_body: body);
            commits = new Gee.ArrayList<Oid?> ();
        }

        public RevertPlan.ready (Gee.ArrayList<Oid?> commits, int dirty_count) {
            Object (allowed: true, dirty_count: dirty_count);
            this.commits = commits;
        }
    }

    /** Bounded preview list of commits for a range (e.g. `HEAD..source` or `source..HEAD`). */
    public class CommitRangePreview : GLib.Object {
        public Gee.ArrayList<Commit> commits { get; private set; }
        public int total_count { get; construct; }
        public int truncated_count { get; construct; }

        public CommitRangePreview (Gee.ArrayList<Commit> commits, int total_count, int truncated_count) {
            Object (total_count: total_count, truncated_count: truncated_count);
            this.commits = commits;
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
                summary = _("Undid %s — commit message prepended to draft in commit box").printf (
                    det.commit.oid.short_hex ()
                );
            } else if (commit_msg != "") {
                summary = _("Undid %s — commit message placed in commit box").printf (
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

        public static AbortOperationPlan plan_abort_operation (
            RepositoryStatusViewModel? status_vm,
            OperationState? op = null,
            string? restore_short_oid = null
        ) {
            string label = (status_vm != null && status_vm.abort_label != "")
                ? status_vm.abort_label
                : "Abort Operation";
            if (op == null) {
                return new AbortOperationPlan (label);
            }
            switch (op.kind) {
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE:
                    string target = (restore_short_oid != null && restore_short_oid != "")
                        ? restore_short_oid
                        : "its original commit";
                    return new AbortOperationPlan (
                        "Abort Rebase",
                        "Abort Rebase?",
                        "Abort the rebase? Commits already rebased are discarded; your branch returns to %s.".printf (target)
                    );
                case RepoState.CHERRY_PICKING:
                    return new AbortOperationPlan (
                        "Abort Cherry-Pick",
                        "Abort Cherry-Pick?",
                        "Discard uncommitted conflict resolutions and return to the pre-cherry-pick commit."
                    );
                case RepoState.REVERTING:
                    return new AbortOperationPlan (
                        "Abort Revert",
                        "Abort Revert?",
                        "Discard uncommitted conflict resolutions and return to the pre-revert commit."
                    );
                case RepoState.SQUASH_MERGING:
                    return new AbortOperationPlan (
                        "Abort Merge",
                        "Abort Merge?",
                        "Discard staged and conflicted squash merge changes and restore HEAD."
                    );
                case RepoState.UNMERGED:
                    return new AbortOperationPlan (
                        "Reset Conflicted Files",
                        "Reset Conflicted Files?",
                        "Reset %u conflicted %s to HEAD and clear unmerged entries?".printf (
                            op.conflict_count, op.conflict_count == 1 ? "file" : "files"
                        )
                    );
                default:
                    return new AbortOperationPlan (label);
            }
        }

        public static async AbortOperationPlan plan_abort_operation_for_session (
            RepositorySession session,
            RepositoryStatusViewModel? status_vm
        ) {
            var op = session.operation;
            string? short_oid = null;
            if (op.kind == RepoState.REBASING || op.kind == RepoState.REBASE_INTERACTIVE) {
                try {
                    string? raw = yield session.backend.read_git_file (session.info, "rebase-merge/orig-head");
                    if (raw == null) {
                        raw = yield session.backend.read_git_file (session.info, "rebase-apply/orig-head");
                    }
                    if (raw != null) {
                        var parsed = Oid.parse (raw.strip ());
                        if (parsed != null) {
                            short_oid = parsed.short_hex ();
                        }
                    }
                } catch (GLib.Error e) {
                    // ignore
                }
            }
            return plan_abort_operation (status_vm, op, short_oid);
        }

        public static SkipOperationPlan plan_skip_operation (OperationState op) {
            string what = op.stopped_oid != null
                ? "commit %s".printf (op.stopped_oid.short_hex ())
                : "this commit";
            return new SkipOperationPlan (
                "Skip Commit?",
                "Skip %s? Its changes won't be applied.".printf (what)
            );
        }

        public static async OpOutcome? execute_abort_operation (RepositorySession session) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.abort_operation ();
        }

        public static async OpOutcome? execute_continue_operation (RepositorySession session) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.continue_operation ();
        }

        public static async OpOutcome? execute_skip_operation (RepositorySession session) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.skip_operation ();
        }

        public static async OpOutcome? execute_resolve_conflict (
            RepositorySession session,
            string path,
            ConflictResolution resolution
        ) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.resolve_conflict (path, resolution);
        }

        public static async OpOutcome? execute_restore_conflict (RepositorySession session, string path) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.restore_conflict (path);
        }

        public static async OpOutcome? revert_commit (RepositorySession session, Oid target) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.revert (target);
        }

        public static MergePlan plan_merge (RepositorySession session, string source_raw) {
            string source = source_raw.strip ();
            if (source == "") {
                return new MergePlan.refused ("No Merge Source Selected", "Select a branch or tag to merge.");
            }
            if (session.operation.kind != RepoState.CLEAN) {
                return new MergePlan.refused (
                    "Operation in Progress",
                    "Finish or abort the current operation before starting a merge."
                );
            }
            string current = (session.head != null && !session.head.detached && session.head.branch != null)
                ? session.head.branch
                : "HEAD";
            if (session.head != null && !session.head.detached && session.head.branch == source) {
                return new MergePlan.refused (
                    "Cannot Merge Branch Into Itself",
                    "'%s' is currently checked out; choose a different source branch or tag.".printf (source)
                );
            }

            bool is_tag = false;
            if (session.refs != null) {
                foreach (var r in session.refs) {
                    if (r.kind == RefKind.TAG && r.short_name == source) {
                        is_tag = true;
                        break;
                    }
                }
            }
            string default_msg = is_tag
                ? "Merge tag '%s' into %s".printf (source, current)
                : "Merge branch '%s' into %s".printf (source, current);

            MergeMode ff_mode = MergeMode.DEFAULT;
            if (session.config != null) {
                string? ff_cfg = session.config.get_string ("merge.ff");
                if (ff_cfg != null) {
                    string low = ff_cfg.strip ().ascii_down ();
                    if (low == "only") {
                        ff_mode = MergeMode.FF_ONLY;
                    } else if (low == "false" || low == "no") {
                        ff_mode = MergeMode.NO_FF;
                    }
                }
            }

            int dirty = count_discardable_changes (session.status);
            bool auto_cfg = session.config != null && session.config.get_bool ("merge.autoStash", false);
            return new MergePlan.ready (source, current, default_msg, ff_mode, dirty, auto_cfg);
        }

        public static RebasePlan plan_rebase (RepositorySession session, string source_raw) {
            string source = source_raw.strip ();
            if (session.operation.kind != RepoState.CLEAN) {
                return new RebasePlan.refused (
                    "Operation in Progress",
                    "Finish or abort the current operation before starting a rebase."
                );
            }
            if (session.head == null || session.head.unborn || session.head.detached
                || session.head.branch == null || session.head.branch == "") {
                return new RebasePlan.refused (
                    "Detached HEAD",
                    "Check out a branch first before rebasing."
                );
            }
            if (source == "") {
                return new RebasePlan.refused ("No Upstream Selected", "Select a branch or tag to rebase onto.");
            }
            if (session.head.branch == source) {
                return new RebasePlan.refused (
                    "Cannot Rebase Branch Onto Itself",
                    "'%s' is currently checked out; choose a different target branch.".printf (source)
                );
            }
            int dirty = count_discardable_changes (session.status);
            bool auto_cfg = session.config != null && session.config.get_bool ("rebase.autoStash", false);
            return new RebasePlan.ready (source, session.head.branch, dirty, auto_cfg);
        }

        public static async CherryPickPlan plan_cherry_pick (
            RepositorySession session,
            Gee.List<Commit> commits,
            GLib.Cancellable? c = null
        ) {
            if (session.operation.kind != RepoState.CLEAN) {
                return new CherryPickPlan.refused (
                    "Operation in Progress",
                    "Finish or abort the current operation before cherry-picking."
                );
            }
            if (session.head == null || session.head.unborn || session.head.oid == null) {
                return new CherryPickPlan.refused (
                    "Unborn Branch",
                    "Create an initial commit on HEAD before cherry-picking."
                );
            }
            if (commits.size == 0) {
                return new CherryPickPlan.refused (
                    "No Commits Selected",
                    "Select one or more commits to cherry-pick."
                );
            }

            // Order oldest first: preserve ancestor-before-descendant and ascending timestamp.
            var ordered = new Gee.ArrayList<Commit> ();
            ordered.add_all (commits);
            ordered.sort ((a, b) => {
                if (Oid.equal (a.oid, b.oid)) {
                    return 0;
                }
                foreach (var pa in a.parents) {
                    if (Oid.equal (pa, b.oid)) {
                        return 1; // b is parent of a -> b is older
                    }
                }
                foreach (var pb in b.parents) {
                    if (Oid.equal (pb, a.oid)) {
                        return -1; // a is parent of b -> a is older
                    }
                }
                return a.committer.when.compare (b.committer.when);
            });

            var oids = new Gee.ArrayList<Oid?> ();
            var subjects = new Gee.ArrayList<string> ();
            bool needs_mainline = false;
            Oid? merge_oid = null;
            var parent_subjects = new Gee.ArrayList<string> ();

            foreach (var cm in ordered) {
                if (Oid.equal (cm.oid, session.head.oid)) {
                    return new CherryPickPlan.refused (
                        "Already Reachable",
                        "Commit %s is already reachable from HEAD.".printf (cm.oid.short_hex ())
                    );
                }
                var q = new LogQuery ();
                q.revisions.add ("HEAD..%s".printf (cm.oid.hex));
                q.max_count = 1;
                var sink = new CommitListSink ();
                try {
                    yield session.backend.log (session.info, q, sink, c);
                    if (sink.items.size == 0) {
                        return new CherryPickPlan.refused (
                            "Already Reachable",
                            "Commit %s is already reachable from HEAD.".printf (cm.oid.short_hex ())
                        );
                    }
                } catch (GLib.Error e) {
                    // If backend cannot verify ancestry, let git decide at execution time.
                }

                if (cm.parents.size > 1 && !needs_mainline) {
                    needs_mainline = true;
                    merge_oid = cm.oid;
                    int idx = 1;
                    foreach (var p in cm.parents) {
                        string psubj = "";
                        try {
                            var det = yield session.backend.commit_details (session.info, p, c);
                            psubj = det.commit.subject;
                        } catch (GLib.Error e) {
                            psubj = p.short_hex ();
                        }
                        parent_subjects.add ("Parent #%d (%s): %s".printf (idx, p.short_hex (), psubj));
                        idx++;
                    }
                }
                oids.add (cm.oid);
                subjects.add ("%s  %s".printf (cm.oid.short_hex (), cm.subject));
            }

            int dirty = count_discardable_changes (session.status);
            return new CherryPickPlan.ready (oids, subjects, needs_mainline, merge_oid, parent_subjects, dirty);
        }

        public static RevertPlan plan_revert (RepositorySession session, Gee.List<Commit> commits) {
            if (session.operation.kind != RepoState.CLEAN) {
                return new RevertPlan.refused (
                    "Operation in Progress",
                    "Finish or abort the current operation before reverting."
                );
            }
            if (session.head == null || session.head.unborn || session.head.oid == null) {
                return new RevertPlan.refused ("Unborn Branch", "No commits to revert on an unborn branch.");
            }
            if (commits.size == 0) {
                return new RevertPlan.refused ("No Commits Selected", "Select one or more commits to revert.");
            }
            // Multi-commit revert applies newest-first (matching `git revert A..B`)
            // so later commits that build on earlier ones revert cleanly without conflicts.
            var oids = new Gee.ArrayList<Oid?> ();
            for (int i = commits.size - 1; i >= 0; i--) {
                var cm = commits.get (i);
                if (cm.parents.size > 1) {
                    return new RevertPlan.refused (
                        "Cannot Revert Merge Commit",
                        "Commit %s is a merge commit; revert individual non-merge commits instead.".printf (
                            cm.oid.short_hex ()
                        )
                    );
                }
                oids.add (cm.oid);
            }
            int dirty = count_discardable_changes (session.status);
            return new RevertPlan.ready (oids, dirty);
        }

        public static async CommitRangePreview load_range_preview (
            RepositorySession session,
            string range,
            int cap = 200,
            GLib.Cancellable? c = null
        ) {
            var q = new LogQuery ();
            q.revisions.add (range);
            q.max_count = cap;
            var sink = new CommitListSink ();
            try {
                yield session.backend.log (session.info, q, sink, c);
            } catch (GLib.Error e) {
                return new CommitRangePreview (new Gee.ArrayList<Commit> (), 0, 0);
            }
            int take = sink.items.size;
            int total = take;
            if (take >= cap) {
                try {
                    int exact = yield session.backend.count_range (session.info, range, c);
                    total = int.max (take, exact);
                } catch (GLib.Error e) {
                    total = take;
                }
            }
            int trunc = int.max (0, total - take);
            return new CommitRangePreview (sink.items, total, trunc);
        }

        public static async OpOutcome? execute_restore_autostash (RepositorySession session) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            string? saved_oid = session.operation.autostash_ref;
            int idx = -1;
            if (saved_oid != null && saved_oid != "" && session.stashes != null) {
                for (int i = 0; i < session.stashes.size; i++) {
                    if (session.stashes.get (i).oid.hex == saved_oid) {
                        idx = i;
                        break;
                    }
                }
            }
            if (idx < 0) {
                yield execute_dismiss_autostash (session);
                return null;
            }
            var outcome = yield ops.stash_apply (idx, true, Oid.parse (saved_oid));
            if (outcome != null && outcome.ok) {
                try {
                    yield ops.backend.clear_autostash_marker (session.info);
                } catch (GLib.Error e) {}
                yield session.refresh_now (RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.STATUS);
            }
            return outcome;
        }

        public static async void execute_dismiss_autostash (RepositorySession session) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            try {
                yield ops.backend.clear_autostash_marker (session.info);
            } catch (GLib.Error e) {}
            yield session.refresh_now (RefreshScope.STATE);
        }

        public static async OpOutcome? execute_merge (RepositorySession session, MergeRequest req) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.merge (req);
        }

        public static async OpOutcome? execute_rebase (RepositorySession session, RebaseRequest req) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.rebase (req);
        }

        public static async OpOutcome? execute_cherry_pick (RepositorySession session, CherryPickRequest req) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.cherry_pick (req);
        }

        public static async OpOutcome? execute_revert_many (RepositorySession session, RevertRequest req) {
            var ops = session.operations;
            if (ops == null) {
                return null;
            }
            return yield ops.revert_many (req);
        }

        public static async Commit? load_commit_by_oid (RepositorySession session, Oid oid) {
            var q = new LogQuery ();
            q.max_count = 1;
            q.revisions.add (oid.hex);
            var sink = new CommitListSink ();
            try {
                yield session.backend.log (session.info, q, sink);
                return sink.items.size > 0 ? sink.items.get (0) : null;
            } catch (GLib.Error e) {
                return null;
            }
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
