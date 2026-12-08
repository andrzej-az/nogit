using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One commit row in the Merge / Rebase / Cherry-Pick preview list. */
    public class MrcPreviewRow : GLib.Object {
        public string oid_short { get; construct; }
        public string subject { get; construct; }
        public string author { get; construct; }
        public bool is_more_row { get; construct; default = false; }

        public MrcPreviewRow (string oid_short, string subject, string author, bool is_more_row = false) {
            Object (oid_short: oid_short, subject: subject, author: author, is_more_row: is_more_row);
        }
    }

    /**
     * ViewModel for `dialogs_workflow.ui#dialog_merge_rebase_cherrypick`:
     * switches between Merge / Rebase / Cherry-Pick, validates with {@link HistoryCommands},
     * streams bounded 200-row commit previews, and mirrors in-progress operation controls.
     */
    public class MergeRebaseCherryPickViewModel : RepositoryViewModel {
        public const int MODE_MERGE = 0;
        public const int MODE_REBASE = 1;
        public const int MODE_CHERRYPICK = 2;

        public int mode { get; set; default = MODE_MERGE; }
        public Gee.ArrayList<string> sources { get; private set; default = new Gee.ArrayList<string> (); }
        public string selected_source { get; set; default = ""; }
        public string current_head_label { get; private set; default = "HEAD"; }
        public string description_text { get; private set; default = ""; }

        public MergeMode merge_mode { get; set; default = MergeMode.DEFAULT; }
        public string merge_message { get; set; default = ""; }
        public bool merge_message_custom { get; set; default = false; }
        public bool show_merge_options { get; private set; default = true; }
        public bool show_merge_message { get; private set; default = false; }
        public bool show_source_row { get; private set; default = true; }
        public bool autostash { get; set; default = false; }

        public Gee.ArrayList<Commit> selected_commits { get; private set; default = new Gee.ArrayList<Commit> (); }
        public GLib.ListStore preview_rows { get; private set; }
        public string preview_count_text { get; private set; default = ""; }

        public string? validation_message { get; private set; default = null; }
        public bool can_execute { get; private set; default = false; }
        public string action_label { get; private set; default = ""; }
        public int dirty_count { get; private set; default = 0; }

        // In-progress state mirror (drives bottom status card)
        public bool op_active { get; private set; default = false; }
        public string op_title { get; private set; default = ""; }
        public string op_detail { get; private set; default = ""; }
        public string op_badge { get; private set; default = ""; }
        public bool op_has_conflicts { get; private set; default = false; }
        public bool op_can_continue { get; private set; default = false; }
        public bool op_can_skip { get; private set; default = false; }
        public bool op_can_abort { get; private set; default = false; }

        public signal void sources_changed ();

        private int preview_seq = 0;
        private RepositoryOperations? ops = null;

        public MergeRebaseCherryPickViewModel (
            RepositorySession session,
            int initial_mode = MODE_MERGE,
            Gee.List<Commit>? initial_commits = null
        ) {
            Object (session: session);
            mode = initial_mode;
            if (initial_commits != null) {
                selected_commits.add_all (initial_commits);
            }
            apply_initial_defaults ();
            refresh_all ();
        }

        construct {
            preview_count_text = ngettext ("%d commit", "%d commits", 0).printf (0);
            action_label = _("Merge");
            preview_rows = new GLib.ListStore (typeof (MrcPreviewRow));
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_busy_changed);
            }
            notify["mode"].connect (on_mode_changed);
            notify["selected-source"].connect (on_source_or_mode_changed);
            notify["merge-mode"].connect (update_merge_message_visibility);
        }

        public override void dispose_vm () {
            if (ops != null) {
                ops.notify["busy"].disconnect (on_busy_changed);
                ops = null;
            }
            base.dispose_vm ();
        }

        public void replace_selected_commits (Gee.List<Commit> commits) {
            selected_commits.clear ();
            selected_commits.add_all (commits);
            on_source_or_mode_changed ();
        }

        private void on_busy_changed () {
            update_validation_and_op ();
        }

        protected override void on_operation_changed () {
            refresh_all ();
        }

        protected override void on_state_changed () {
            refresh_all ();
        }

        protected override void on_refs_changed () {
            rebuild_sources ();
            refresh_all ();
        }

        protected override void on_head_changed () {
            rebuild_sources ();
            refresh_all ();
        }

        protected override void on_status_changed () {
            update_validation_and_op ();
        }

        private void apply_initial_defaults () {
            rebuild_sources ();
            var plan = HistoryCommands.plan_merge (session, selected_source);
            if (plan.allowed) {
                merge_mode = plan.default_mode;
                merge_message = plan.default_message;
                autostash = plan.autostash_configured;
            }
        }

        private void on_mode_changed () {
            if (mode == MODE_MERGE) {
                var plan = HistoryCommands.plan_merge (session, selected_source);
                if (plan.allowed) {
                    if (!merge_message_custom) {
                        merge_message = plan.default_message;
                    }
                    autostash = plan.autostash_configured;
                }
            } else if (mode == MODE_REBASE) {
                var plan = HistoryCommands.plan_rebase (session, selected_source);
                if (plan.allowed) {
                    autostash = plan.autostash_configured;
                }
            }
            on_source_or_mode_changed ();
        }

        private void on_source_or_mode_changed () {
            if (mode == MODE_MERGE && !merge_message_custom) {
                var plan = HistoryCommands.plan_merge (session, selected_source);
                if (plan.allowed) {
                    merge_message = plan.default_message;
                }
            }
            update_validation_and_op ();
            refresh_preview.begin ();
        }

        private void update_merge_message_visibility () {
            show_merge_options = (mode == MODE_MERGE);
            show_merge_message = (mode == MODE_MERGE && merge_mode == MergeMode.NO_FF);
            show_source_row = (mode != MODE_CHERRYPICK);
        }

        private void refresh_all () {
            if (sources.size == 0) {
                rebuild_sources ();
            }
            if (session.head != null) {
                if (session.head.unborn) {
                    current_head_label = "unborn";
                } else if (session.head.detached) {
                    current_head_label = session.head.oid != null
                        ? "HEAD (%s)".printf (session.head.oid.short_hex ())
                        : "HEAD";
                } else {
                    current_head_label = session.head.branch ?? "HEAD";
                }
            }
            update_validation_and_op ();
            refresh_preview.begin ();
        }

        private void rebuild_sources () {
            var next = new Gee.ArrayList<string> ();
            string? cur = (session.head != null && !session.head.detached) ? session.head.branch : null;
            if (session.refs != null) {
                var local = new Gee.ArrayList<string> ();
                var remote = new Gee.ArrayList<string> ();
                var tags = new Gee.ArrayList<string> ();
                foreach (var r in session.refs) {
                    if (r.kind == RefKind.LOCAL_BRANCH) {
                        if (r.short_name != cur) {
                            local.add (r.short_name);
                        }
                    } else if (r.kind == RefKind.REMOTE_BRANCH && r.symref_target == null) {
                        remote.add (r.short_name);
                    } else if (r.kind == RefKind.TAG) {
                        tags.add (r.short_name);
                    }
                }
                next.add_all (local);
                next.add_all (remote);
                next.add_all (tags);
            }
            sources = next;
            if (selected_source == "" || !(selected_source in sources)) {
                selected_source = (sources.size > 0) ? sources.get (0) : "";
            }
            sources_changed ();
        }

        private void update_validation_and_op () {
            update_merge_message_visibility ();
            dirty_count = HistoryCommands.count_discardable_changes (session.status);

            bool busy = (ops != null && ops.busy);
            if (mode == MODE_MERGE) {
                action_label = _("Merge");
                var plan = HistoryCommands.plan_merge (session, selected_source);
                if (!plan.allowed) {
                    validation_message = plan.refuse_body;
                    description_text = plan.refuse_title ?? _("Cannot merge");
                    can_execute = false;
                } else {
                    validation_message = null;
                    description_text = _("Merge '%s' into %s").printf (plan.source, plan.target_branch);
                    can_execute = !busy;
                }
            } else if (mode == MODE_REBASE) {
                action_label = _("Rebase");
                var plan = HistoryCommands.plan_rebase (session, selected_source);
                if (!plan.allowed) {
                    validation_message = plan.refuse_body;
                    description_text = plan.refuse_title ?? _("Cannot rebase");
                    can_execute = false;
                } else {
                    validation_message = null;
                    description_text = _("Replay commits from '%s' onto '%s'").printf (plan.current_branch, plan.source);
                    can_execute = !busy;
                }
            } else {
                action_label = _("Cherry-Pick");
                description_text = selected_commits.size == 0
                    ? "Select one or more commits in the Graph to cherry-pick onto %s".printf (current_head_label)
                    : "Cherry-pick %d %s onto %s".printf (
                        selected_commits.size,
                        selected_commits.size == 1 ? "commit" : "commits",
                        current_head_label
                    );
                if (session.operation.kind != RepoState.CLEAN) {
                    validation_message = _("Finish or abort the current operation first.");
                    can_execute = false;
                } else if (selected_commits.size == 0) {
                    validation_message = _("No commits selected.");
                    can_execute = false;
                } else {
                    validation_message = null;
                    can_execute = !busy;
                }
            }

            // Mirror operation state
            var op = session.operation;
            op_active = (op.kind != RepoState.CLEAN);
            if (!op_active) {
                op_title = "";
                op_detail = "";
                op_badge = "";
                op_has_conflicts = false;
                op_can_continue = false;
                op_can_skip = false;
                op_can_abort = false;
            } else {
                op_has_conflicts = (op.conflict_count > 0);
                op_badge = op_has_conflicts
                    ? ngettext ("Conflict: 1 file", "Conflicts: %u files", op.conflict_count).printf (op.conflict_count)
                    : _("Ready");
                if (op.conflicted_paths.size == 1) {
                    op_badge = _("Conflict: %s").printf (op.conflicted_paths.get (0));
                }
                op_title = op.kind == RepoState.MERGING
                    ? (op.merge_source ?? _("Merge in Progress"))
                    : (op.kind == RepoState.SQUASH_MERGING
                        ? _("Squash Merge in Progress")
                        : ((op.kind == RepoState.REBASING || op.kind == RepoState.REBASE_INTERACTIVE)
                            ? _("Rebase in Progress")
                            : (op.kind == RepoState.CHERRY_PICKING ? _("Cherry-Pick in Progress") : _("Operation in Progress"))));
                op_detail = op_has_conflicts
                    ? _("Resolve conflicted files in Conflict Solver, or abort to restore %s.").printf (current_head_label)
                    : _("All conflicts resolved. Click Continue or Commit to conclude, or Abort to cancel.");
                op_can_continue = op.can_continue && !op_has_conflicts && !busy;
                op_can_skip = op.can_skip && !busy;
                op_can_abort = op.can_abort && !busy;
            }
        }

        private async void refresh_preview () {
            int seq = ++preview_seq;
            if (mode == MODE_CHERRYPICK) {
                preview_rows.remove_all ();
                // Order oldest first for display & execution.
                var ordered = new Gee.ArrayList<Commit> ();
                ordered.add_all (selected_commits);
                ordered.sort ((a, b) => a.committer.when.compare (b.committer.when));
                int cap = int.min (ordered.size, 200);
                for (int i = 0; i < cap; i++) {
                    var cm = ordered.get (i);
                    preview_rows.append (new MrcPreviewRow (cm.oid.short_hex (), cm.subject, cm.author.name));
                }
                if (ordered.size > 200) {
                    int extra = ordered.size - 200;
                    preview_rows.append (new MrcPreviewRow ("", "and %d more".printf (extra), "", true));
                    preview_count_text = _("%d commits selected (showing 200)").printf (ordered.size);
                } else {
                    preview_count_text = ordered.size == 1
                        ? "1 commit selected"
                        : "%d commits selected".printf (ordered.size);
                }
                return;
            }

            if (selected_source.strip () == "" || session.head == null || session.head.unborn) {
                preview_rows.remove_all ();
                preview_count_text = _("0 commits");
                return;
            }

            string range = (mode == MODE_MERGE)
                ? "HEAD..%s".printf (selected_source)
                : "%s..HEAD".printf (selected_source);
            var preview = yield HistoryCommands.load_range_preview (session, range, 200);
            if (seq != preview_seq || session.closed) {
                return;
            }
            preview_rows.remove_all ();
            foreach (var cm in preview.commits) {
                preview_rows.append (new MrcPreviewRow (cm.oid.short_hex (), cm.subject, cm.author.name));
            }
            if (preview.truncated_count > 0) {
                preview_rows.append (new MrcPreviewRow ("", "and %d more".printf (preview.truncated_count), "", true));
                preview_count_text = _("%d commits (showing 200, and %d more)").printf (
                    preview.total_count, preview.truncated_count
                );
            } else if (preview.total_count == 0) {
                preview_count_text = mode == MODE_MERGE
                    ? "0 commits (already up to date with HEAD)"
                    : "0 commits (nothing to replay)";
            } else {
                preview_count_text = preview.total_count == 1
                    ? "1 commit"
                    : "%d commits".printf (preview.total_count);
            }
        }
    }
}
