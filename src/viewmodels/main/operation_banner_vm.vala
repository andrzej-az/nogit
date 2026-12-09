using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One conflicted file row shown inside the OperationBanner expander. */
    public class ConflictedFileRow : GLib.Object {
        public string path { get; construct; }
        public ConflictKind kind { get; construct; }
        public bool is_submodule { get; construct; default = false; }

        public string kind_label {
            owned get {
                switch (kind) {
                    case ConflictKind.BOTH_MODIFIED: return _("Both modified");
                    case ConflictKind.BOTH_ADDED: return _("Both added");
                    case ConflictKind.DELETED_BY_US: return _("Deleted by current");
                    case ConflictKind.DELETED_BY_THEM: return _("Deleted by incoming");
                    case ConflictKind.ADDED_BY_US: return _("Added by current");
                    case ConflictKind.ADDED_BY_THEM: return _("Added by incoming");
                    case ConflictKind.BOTH_DELETED: return _("Both deleted");
                    default: return _("Conflict");
                }
            }
        }

        public ConflictedFileRow (string path, ConflictKind kind, bool is_submodule = false) {
            Object (path: path, kind: kind, is_submodule: is_submodule);
        }
    }

    /**
     * Drives the in-progress operation banner in the Log, Working Tree, and Standard windows
     * from {@link RepositorySession.operation}.
     */
    public class OperationBannerViewModel : RepositoryViewModel {
        public bool visible { get; private set; default = false; }
        public bool is_warning { get; private set; default = false; }
        public string title { get; private set; default = ""; }
        public string detail { get; private set; default = ""; }
        public string stash_note { get; private set; default = ""; }
        public GLib.ListStore conflicted { get; private set; }
        public uint conflict_count { get; private set; default = 0; }
        public bool has_conflicts { get; private set; default = false; }
        public string conflicts_expander_label { get; private set; default = ""; }
        public bool can_continue { get; private set; default = false; }
        public bool show_continue { get; private set; default = false; }
        public bool can_skip { get; private set; default = false; }
        public bool can_abort { get; private set; default = false; }
        public bool show_commit { get; private set; default = false; }
        public bool can_commit { get; private set; default = false; }
        public bool can_amend { get; private set; default = false; }
        public bool can_open_solver { get; private set; default = false; }
        public string continue_tooltip { get; private set; default = ""; }
        public string abort_label { get; private set; default = ""; }
        public string commit_label { get; private set; default = ""; }
        public string? git_flow_note { get; private set; default = null; }
        public bool show_git_flow_finish { get; private set; default = false; }
        public bool show_restore_autostash { get; private set; default = false; }
        public bool show_rebuild_index { get; private set; default = false; }
        public bool show_absorb_gitdirs { get; private set; default = false; }

        private RepositoryOperations? ops = null;
        private Oid? subject_oid = null;
        private string? subject_text = null;
        private GLib.Cancellable? subject_cancel = null;
        private GLib.Cancellable? gf_check_cancel = null;
        private string? gf_checked_key = null;
        private bool gf_merge_concluded = true;
        private ulong refreshed_sig = 0;

        public OperationBannerViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            abort_label = _("Abort");
            commit_label = _("Commit…");
            conflicted = new GLib.ListStore (typeof (ConflictedFileRow));
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_busy_changed);
            }
            refreshed_sig = session.refreshed.connect (on_session_refreshed);
            session.submodules_changed.connect (on_submodules_changed);
            sync_from_session ();
            rebuild ();
        }

        public override void dispose_vm () {
            if (subject_cancel != null) {
                subject_cancel.cancel ();
                subject_cancel = null;
            }
            if (gf_check_cancel != null) {
                gf_check_cancel.cancel ();
                gf_check_cancel = null;
            }
            if (refreshed_sig != 0) {
                session.disconnect (refreshed_sig);
                refreshed_sig = 0;
            }
            session.submodules_changed.disconnect (on_submodules_changed);
            if (ops != null) {
                ops.notify["busy"].disconnect (on_busy_changed);
                ops = null;
            }
            base.dispose_vm ();
        }

        private void on_busy_changed () {
            rebuild ();
        }

        private void on_submodules_changed () {
            rebuild ();
        }

        private void on_session_refreshed (RefreshScope scope) {
            if ((scope & (RefreshScope.STATE | RefreshScope.REFS | RefreshScope.HEAD | RefreshScope.STASHES)) != 0
                || session.last_error != null || show_rebuild_index) {
                gf_checked_key = null;
                rebuild ();
            }
        }

        protected override void on_operation_changed () {
            rebuild ();
        }

        protected override void on_state_changed () {
            rebuild ();
        }

        protected override void on_status_changed () {
            rebuild ();
        }

        private async void verify_paused_gf_merge (GitFlowFinishState st, string key) {
            if (gf_check_cancel != null) {
                gf_check_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            gf_check_cancel = cancel;
            string step0 = st.steps.size > 0 ? st.steps.get (0) : "";
            string target = (step0 == "merge_master") ? st.master : st.develop;
            bool merged = yield GitFlowCommands.is_branch_merged_into (session, st.branch, target, cancel);
            if (!cancel.is_cancelled () && !session.closed) {
                gf_checked_key = key;
                gf_merge_concluded = merged;
                rebuild ();
            }
        }

        private void rebuild () {
            var op = session.operation;
            var paused_gf = GitFlowCommands.read_paused_finish (session);
            if (op.kind == RepoState.CLEAN) {
                if (subject_cancel != null) {
                    subject_cancel.cancel ();
                    subject_cancel = null;
                }
                subject_oid = null;
                subject_text = null;
                if (paused_gf != null && paused_gf.steps.size > 0) {
                    string step0 = paused_gf.steps.get (0);
                    bool pending_merge = (step0 == "merge_master" || step0 == "merge_develop");
                    if (pending_merge) {
                        string target = (step0 == "merge_master") ? paused_gf.master : paused_gf.develop;
                        string key = "%s|%s|%s|%d".printf (
                            paused_gf.branch, target,
                            session.head != null && session.head.oid != null ? session.head.oid.hex : "",
                            paused_gf.steps.size
                        );
                        if (gf_checked_key != key) {
                            verify_paused_gf_merge.begin (paused_gf, key);
                        }
                    }
                    bool merge_done = !pending_merge || gf_merge_concluded;
                    int rem = pending_merge && merge_done
                        ? int.max (1, paused_gf.steps.size - 1)
                        : paused_gf.steps.size;
                    string note = ngettext (
                        "Git-flow finish paused: %d step left",
                        "Git-flow finish paused: %d steps left",
                        (ulong) rem
                    ).printf (rem);
                    visible = true;
                    is_warning = !merge_done;
                    title = _("Git-flow finish paused (%s)").printf (paused_gf.branch);
                    if (pending_merge && !merge_done) {
                        string target = (step0 == "merge_master") ? paused_gf.master : paused_gf.develop;
                        detail = _("Merge into %s was aborted — click Finish Remaining Steps to retry the merge, or Cancel Finish").printf (target);
                    } else {
                        detail = ngettext (
                            "Merge concluded — %d step left to complete finish",
                            "Merge concluded — %d steps left to complete finish",
                            (ulong) rem
                        ).printf (rem);
                    }
                    stash_note = "";
                    conflict_count = 0;
                    has_conflicts = false;
                    conflicts_expander_label = "";
                    can_continue = false;
                    show_continue = false;
                    can_skip = false;
                    can_abort = false;
                    show_commit = false;
                    can_commit = false;
                    can_amend = false;
                    can_open_solver = false;
                    continue_tooltip = "";
                    abort_label = _("Abort");
                    git_flow_note = note;
                    show_git_flow_finish = true;
                    show_restore_autostash = false;
                    if (conflicted.get_n_items () > 0) {
                        conflicted.remove_all ();
                    }
                    return;
                }
                if (op.autostash_ref != null && op.autostash_ref != "") {
                    int stash_idx = -1;
                    if (session.stashes != null) {
                        for (int i = 0; i < session.stashes.size; i++) {
                            if (session.stashes.get (i).oid.hex == op.autostash_ref) {
                                stash_idx = i;
                                break;
                            }
                        }
                    }
                    if (stash_idx >= 0) {
                        string op_word = (op.autostash_op == "revert") ? _("revert") : _("cherry-pick");
                        visible = true;
                        is_warning = false;
                        title = _("Restorable Stashed Changes");
                        detail = _("Your stashed changes from the %s are still in stash@{%d}: Restore").printf (
                            op_word, stash_idx
                        );
                        stash_note = "";
                        conflict_count = 0;
                        has_conflicts = false;
                        conflicts_expander_label = "";
                        can_continue = false;
                        show_continue = false;
                        can_skip = false;
                        can_abort = false;
                        show_commit = false;
                        can_commit = false;
                        can_amend = false;
                        can_open_solver = false;
                        continue_tooltip = "";
                        abort_label = _("Abort");
                        git_flow_note = null;
                        show_git_flow_finish = false;
                        show_restore_autostash = true;
                        if (conflicted.get_n_items () > 0) {
                            conflicted.remove_all ();
                        }
                        return;
                    }
                }
                show_git_flow_finish = false;
                show_restore_autostash = false;
                show_rebuild_index = false;
                show_absorb_gitdirs = false;
                can_continue = false;
                show_continue = false;
                can_skip = false;
                can_abort = false;
                show_commit = false;
                can_commit = false;
                can_amend = false;
                can_open_solver = false;
                conflict_count = 0;
                has_conflicts = false;
                conflicts_expander_label = "";
                stash_note = "";
                git_flow_note = null;
                if (session.last_error is GitError.CORRUPT) {
                    string err_low = (session.last_error.message ?? "").ascii_down ();
                    if ("index file" in err_low || "bad index" in err_low || "smaller than expected" in err_low) {
                        visible = true;
                        is_warning = true;
                        title = _("The index is damaged");
                        detail = _("Rebuild index (`git read-tree HEAD`)… after confirmation; working-tree files are preserved.");
                        show_rebuild_index = true;
                        if (conflicted.get_n_items () > 0) {
                            conflicted.remove_all ();
                        }
                        return;
                    }
                }
                if (session.last_error is GitError.PERMISSION) {
                    visible = true;
                    is_warning = true;
                    title = _("The repository is read-only (permission denied)");
                    detail = _("Reads work, but changes cannot be written without write permission to .git.");
                    if (conflicted.get_n_items () > 0) {
                        conflicted.remove_all ();
                    }
                    return;
                }
                if (session.submodules != null) {
                    foreach (var sm in session.submodules) {
                        if (sm.has_embedded_git_dir) {
                            visible = true;
                            is_warning = false;
                            title = _("Embedded submodule .git directory detected");
                            detail = _("Submodule %s uses an old-style .git directory. Run `git submodule absorbgitdirs`?").printf (sm.path);
                            show_absorb_gitdirs = true;
                            if (conflicted.get_n_items () > 0) {
                                conflicted.remove_all ();
                            }
                            return;
                        }
                    }
                }
                visible = false;
                is_warning = false;
                title = "";
                detail = "";
                stash_note = "";
                conflict_count = 0;
                has_conflicts = false;
                conflicts_expander_label = "";
                can_continue = false;
                show_continue = false;
                can_skip = false;
                can_abort = false;
                show_commit = false;
                can_commit = false;
                can_amend = false;
                can_open_solver = false;
                continue_tooltip = "";
                abort_label = _("Abort");
                git_flow_note = null;
                show_git_flow_finish = false;
                show_restore_autostash = false;
                show_rebuild_index = false;
                show_absorb_gitdirs = false;
                if (conflicted.get_n_items () > 0) {
                    conflicted.remove_all ();
                }
                return;
            }
            show_restore_autostash = false;
            show_rebuild_index = false;

            if (op.stopped_oid != null) {
                if (subject_oid == null || !Oid.equal (subject_oid, op.stopped_oid)) {
                    subject_oid = op.stopped_oid;
                    subject_text = null;
                    load_stopped_subject.begin (op.stopped_oid);
                }
            } else {
                subject_oid = null;
                subject_text = null;
            }

            bool is_busy = (ops != null && ops.busy);
            uint n_conf = op.conflict_count;
            conflict_count = n_conf;
            has_conflicts = n_conf > 0;
            can_open_solver = has_conflicts && !is_busy;
            is_warning = has_conflicts
                || op.stop_reason == OperationStopReason.EXEC_FAILED
                || op.stop_reason == OperationStopReason.EMPTY;

            string conf_summary = ngettext (
                "Conflict in 1 file",
                "Conflict in %u files",
                n_conf
            ).printf (n_conf);
            conflicts_expander_label = ngettext (
                "1 conflicted file",
                "%u conflicted files",
                n_conf
            ).printf (n_conf);

            rebuild_conflicted_list (op);

            string? subj_suffix = (subject_text != null && subject_text != "")
                ? " '%s'".printf (subject_text)
                : "";
            string short_stopped = op.stopped_oid != null ? op.stopped_oid.short_hex () : "";

            string new_title = "";
            string new_detail = "";
            string new_stash = "";
            string new_abort_label = _("Abort");
            bool new_show_continue = false;
            bool new_show_commit = false;
            bool new_can_amend = false;

            switch (op.kind) {
                case RepoState.MERGING:
                    new_title = (op.merge_source != null && op.merge_source != "")
                        ? op.merge_source
                        : _("Merge in progress");
                    new_detail = has_conflicts ? conf_summary : _("Conflicts resolved — ready to commit");
                    new_abort_label = _("Abort Merge");
                    new_show_commit = true;
                    break;
                case RepoState.SQUASH_MERGING:
                    new_title = _("Squash merge in progress");
                    new_detail = has_conflicts ? conf_summary : _("Conflicts resolved — ready to commit");
                    new_abort_label = _("Abort Merge");
                    new_show_commit = true;
                    break;
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE:
                    var tb = new GLib.StringBuilder (_("Rebasing"));
                    if (op.head_name != null && op.head_name != "") {
                        tb.append_c (' ');
                        tb.append (op.head_name);
                    }
                    if (op.onto_oid != null) {
                        tb.append (_(" onto "));
                        tb.append (op.onto_oid.short_hex ());
                    }
                    if (op.step > 0 && op.total > 0) {
                        tb.append (_(" — step %d of %d").printf (op.step, op.total));
                    }
                    new_title = tb.str;
                    if (has_conflicts) {
                        new_detail = conf_summary;
                    } else if (op.stop_reason == OperationStopReason.EDIT) {
                        new_detail = short_stopped != ""
                            ? _("Stopped for editing at %s%s").printf (short_stopped, subj_suffix)
                            : _("Stopped for editing");
                        new_can_amend = true;
                    } else if (op.stop_reason == OperationStopReason.EXEC_FAILED) {
                        new_detail = _("Execution failed — fix and click Continue or Skip");
                    } else if (op.stop_reason == OperationStopReason.EMPTY) {
                        new_detail = short_stopped != ""
                            ? _("Commit %s is already applied or empty").printf (short_stopped)
                            : _("Commit is empty");
                    } else {
                        new_detail = _("Ready to continue");
                    }
                    new_abort_label = _("Abort Rebase");
                    new_show_continue = true;
                    break;
                case RepoState.CHERRY_PICKING:
                    new_title = (op.total > 1 && op.step > 0)
                        ? _("Cherry-picking — step %d of %d").printf (op.step, op.total)
                        : _("Cherry-pick in progress");
                    if (has_conflicts) {
                        new_detail = conf_summary;
                    } else if (op.stop_reason == OperationStopReason.COMMITTED_AWAITING_CONTINUE) {
                        if (op.total > 0) {
                            int left = int.max (1, op.total - op.step);
                            new_detail = ngettext (
                                "Current pick committed — %d commit left; click Continue",
                                "Current pick committed — %d commits left; click Continue",
                                (ulong) left
                            ).printf (left);
                        } else {
                            new_detail = _("Current pick committed — click Continue");
                        }
                    } else if (op.stop_reason == OperationStopReason.EMPTY) {
                        new_detail = short_stopped != ""
                            ? _("Commit %s is already applied: Skip or Continue").printf (short_stopped)
                            : _("Commit is already applied: Skip or Continue");
                    } else if (op.needs_commit) {
                        new_detail = _("Conflicts resolved — click Continue or Commit");
                    } else {
                        new_detail = _("Ready to continue");
                    }
                    if (op.autostash_ref != null && op.autostash_ref != "") {
                        new_stash = _("Your changes are in stash@{0}; they'll be restored when the cherry-pick finishes.");
                    }
                    new_abort_label = _("Abort Cherry-Pick");
                    new_show_continue = true;
                    break;
                case RepoState.REVERTING:
                    new_title = (op.total > 1 && op.step > 0)
                        ? _("Reverting — step %d of %d").printf (op.step, op.total)
                        : _("Revert in progress");
                    if (has_conflicts) {
                        new_detail = conf_summary;
                    } else if (op.stop_reason == OperationStopReason.COMMITTED_AWAITING_CONTINUE) {
                        if (op.total > 0) {
                            int left = int.max (1, op.total - op.step);
                            new_detail = ngettext (
                                "Current revert committed — %d commit left; click Continue",
                                "Current revert committed — %d commits left; click Continue",
                                (ulong) left
                            ).printf (left);
                        } else {
                            new_detail = _("Current revert committed — click Continue");
                        }
                    } else if (op.stop_reason == OperationStopReason.EMPTY) {
                        new_detail = short_stopped != ""
                            ? _("Revert of %s is empty: Skip or Continue").printf (short_stopped)
                            : _("Revert is empty: Skip or Continue");
                    } else if (op.needs_commit) {
                        new_detail = _("Conflicts resolved — click Continue or Commit");
                    } else {
                        new_detail = _("Ready to continue");
                    }
                    if (op.autostash_ref != null && op.autostash_ref != "") {
                        new_stash = _("Your changes are in stash@{0}; they'll be restored when the revert finishes.");
                    }
                    new_abort_label = _("Abort Revert");
                    new_show_continue = true;
                    break;
                case RepoState.UNMERGED:
                    new_title = _("Unmerged files in working tree");
                    new_detail = conf_summary;
                    new_abort_label = _("Reset Conflicted Files…");
                    break;
                case RepoState.APPLYING_MAILBOX:
                    new_title = _("Applying patches (git am)");
                    new_detail = has_conflicts ? conf_summary : _("Patch application in progress");
                    new_abort_label = _("Abort Apply");
                    break;
                case RepoState.BISECTING:
                    new_title = _("Bisect in progress");
                    new_detail = _("Use git bisect in a terminal to finish");
                    new_abort_label = _("Abort");
                    break;
                default:
                    break;
            }

            title = new_title;
            detail = new_detail;
            stash_note = new_stash;
            abort_label = new_abort_label;
            show_continue = new_show_continue;
            can_continue = op.can_continue && !has_conflicts && !is_busy;
            can_skip = op.can_skip && !is_busy;
            can_abort = op.can_abort && !is_busy;
            show_commit = new_show_commit;
            can_commit = new_show_commit && !has_conflicts && !is_busy;
            can_amend = new_can_amend && !is_busy;
            continue_tooltip = has_conflicts
                ? ngettext (
                    "Resolve 1 conflicted file first",
                    "Resolve %u conflicted files first",
                    n_conf
                ).printf (n_conf)
                : "";
            if (paused_gf != null && paused_gf.steps.size > 0) {
                string step0 = paused_gf.steps.get (0);
                bool active_merge = (step0 == "merge_master" || step0 == "merge_develop");
                int rem = active_merge ? int.max (1, paused_gf.steps.size - 1) : paused_gf.steps.size;
                git_flow_note = ngettext (
                    "Git-flow finish paused: %d step left",
                    "Git-flow finish paused: %d steps left",
                    (ulong) rem
                ).printf (rem);
            } else {
                git_flow_note = null;
            }
            show_git_flow_finish = false;
            visible = true;
        }

        private void rebuild_conflicted_list (OperationState op) {
            var kind_by_path = new Gee.HashMap<string, ConflictKind> ();
            var sub_paths = new Gee.HashSet<string> ();
            if (session.status != null) {
                foreach (var e in session.status.entries) {
                    if (e.is_submodule) {
                        sub_paths.add (e.path);
                    }
                    if (e.conflict != ConflictKind.NONE) {
                        kind_by_path.set (e.path, e.conflict);
                    }
                }
            }
            if (session.submodules != null) {
                var flat = new Gee.ArrayList<SubmoduleInfo> ();
                foreach (var sm in session.submodules) {
                    sm.collect_recursive (flat);
                }
                foreach (var sm in flat) {
                    sub_paths.add (sm.path);
                }
            }
            var rows = new Gee.ArrayList<GLib.Object> ();
            foreach (string p in op.conflicted_paths) {
                ConflictKind ck = kind_by_path.has_key (p) ? kind_by_path.get (p) : ConflictKind.BOTH_MODIFIED;
                rows.add (new ConflictedFileRow (p, ck, sub_paths.contains (p)));
            }
            bool same = rows.size == conflicted.get_n_items ();
            for (int i = 0; same && i < rows.size; i++) {
                var a = (ConflictedFileRow) rows.get (i);
                var b = (ConflictedFileRow) conflicted.get_item (i);
                same = (a.path == b.path && a.kind == b.kind && a.is_submodule == b.is_submodule);
            }
            if (!same) {
                conflicted.splice (0, conflicted.get_n_items (), rows.to_array ());
            }
        }

        private async void load_stopped_subject (Oid oid) {
            if (subject_cancel != null) {
                subject_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            subject_cancel = cancel;
            try {
                var det = yield session.backend.commit_details (session.info, oid, cancel);
                if (!cancel.is_cancelled () && subject_oid != null && Oid.equal (subject_oid, oid)) {
                    subject_text = det.commit.subject;
                    rebuild ();
                }
            } catch (GLib.Error e) {
                // ignore transient lookup failure
            }
        }
    }
}
