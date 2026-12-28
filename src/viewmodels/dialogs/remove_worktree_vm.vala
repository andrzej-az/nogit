using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One changed file of a worktree about to be removed. */
    public class RemoveWorktreeFile : GLib.Object {
        public string path { get; construct; }
        /** "M", "A", "D", "R", "?" (untracked) or "U" (conflict). */
        public string status { get; construct; }

        public RemoveWorktreeFile (string path, string status) {
            Object (path: path, status: status);
        }
    }

    /** How far {@link RemoveWorktreeViewModel.remove} got; it resumes from here. */
    public enum RemoveWorktreeStage {
        START,
        WORKTREE_REMOVED,
        BRANCH_DELETED,
        DONE
    }

    /**
     * The Remove Worktree dialog: what would be lost (changed files, commits no remote has),
     * whether to delete the branch and its remote branch too, and where this window goes when
     * it shows the worktree being removed. Call {@link load} once before showing it.
     */
    public class RemoveWorktreeViewModel : RepositoryViewModel {
        public const int MAX_FILES = 50;

        public WorktreeSummary target { get; construct; }

        public bool loaded { get; private set; default = false; }
        /** RemoveWorktreeFile items, at most {@link MAX_FILES}. */
        public GLib.ListStore files { get; private set; }
        /** Changed and untracked files in all. */
        public int change_count { get; private set; default = 0; }
        /** Files not listed ("and n more"). */
        public int more_count { get; private set; default = 0; }
        /** Commits on the branch that no remote-tracking branch has. */
        public int unpushed_count { get; private set; default = 0; }

        /** `git worktree remove` always deletes the folder; shown checked and disabled for now. */
        public bool delete_folder { get { return true; } }
        public bool can_delete_branch { get; private set; default = false; }
        public bool delete_branch { get; set; default = false; }
        /** "origin/feature-x" when the branch has an upstream, else "". */
        public string upstream_label { get; private set; default = ""; }
        public bool can_delete_remote_branch { get; private set; default = false; }
        public bool delete_remote_branch { get; set; default = false; }

        /** "Remove", or "Discard n Changes and Remove". */
        public string primary_label { get; private set; default = ""; }
        /** A warning when deleting the branch loses commits; else "". */
        public string branch_warning { get; private set; default = ""; }
        /** The main worktree's folder when this window shows the one being removed, else "". */
        public string window_moves_to { get; private set; default = ""; }
        /** "This window shows this worktree, so it switches to … first." or "". */
        public string window_note { get; private set; default = ""; }

        /** Locked worktrees are unlocked first; the primary button says so. */
        public bool is_locked { get { return target.is_locked; } }
        /** Why the worktree is locked (it is unlocked first), or that main cannot go; else "". */
        public string locked_note { get; private set; default = ""; }
        /** "No unpushed commits …" or "n commits only on this branch"; "" without a branch. */
        public string unpushed_text { get; private set; default = ""; }
        public bool unpushed_ok { get { return unpushed_count == 0; } }
        /** "3 uncommitted changes" (for the warning block); "" when clean. */
        public string changes_text { get; private set; default = ""; }
        /** The main worktree cannot be removed. */
        public bool can_remove { get { return !target.is_main; } }

        public RemoveWorktreeStage stage { get; private set; default = RemoveWorktreeStage.START; }
        /** Set when deleting the branch stopped because it is not fully merged; retry with force. */
        public bool needs_branch_force { get; private set; default = false; }
        /** What {@link remove} did so far, then what failed ("" while nothing ran). */
        public string progress_message { get; private set; default = ""; }
        private Gee.ArrayList<string> done_steps = new Gee.ArrayList<string> ();

        private string? remote_name = null;
        private string? remote_ref = null;

        public RemoveWorktreeViewModel (RepositorySession session, WorktreeSummary target) {
            Object (session: session, target: target);
        }

        construct {
            files = new GLib.ListStore (typeof (RemoveWorktreeFile));
            string? branch = target.info.branch;
            can_delete_branch = !target.is_main && branch != null && branch != "";
            read_upstream ();
            if (target.is_current && !target.is_main) {
                var main = session.worktrees.main_worktree;
                window_moves_to = main != null ? main.path : "";
                if (main != null) {
                    /* TRANSLATORS: %s is the main worktree's folder name. */
                    window_note = _("This window shows this worktree, so it switches to %s (main) first.").printf (main.display_name);
                }
            }
            if (target.is_main) {
                locked_note = _("This is the main worktree: it holds the repository and cannot be removed.");
            } else if (target.is_locked) {
                string reason = (target.info.lock_reason ?? "").strip ();
                /* TRANSLATORS: %s is the reason given when the worktree was locked. */
                locked_note = reason != "" ? _("This worktree is locked: %s").printf (reason) : _("This worktree is locked.");
            }
            notify["delete-branch"].connect (update_options);
            update_options ();
        }

        public override void dispose_vm () {
            notify["delete-branch"].disconnect (update_options);
            base.dispose_vm ();
        }

        private void read_upstream () {
            string? branch = target.info.branch;
            if (branch == null || branch == "" || session.config == null) {
                return;
            }
            string? remote = session.config.get_string ("branch.%s.remote".printf (branch));
            string? merge = session.config.get_string ("branch.%s.merge".printf (branch));
            if (remote == null || remote == "" || remote == "." || merge == null || !merge.has_prefix ("refs/heads/")) {
                return;
            }
            remote_name = remote;
            remote_ref = merge;
            upstream_label = "%s/%s".printf (remote, merge.substring ("refs/heads/".length));
        }

        private void update_options () {
            can_delete_remote_branch = delete_branch && can_delete_branch && remote_ref != null;
            if (!can_delete_remote_branch && delete_remote_branch) {
                delete_remote_branch = false;
            }
            if (delete_branch && unpushed_count > 0) {
                branch_warning = ngettext (
                    "%d commit on %s is not on any remote and will be lost.",
                    "%d commits on %s are not on any remote and will be lost.",
                    (ulong) unpushed_count
                ).printf (unpushed_count, target.info.branch);
            } else {
                branch_warning = "";
            }
            if (target.is_main) {
                primary_label = _("Remove");
            } else if (is_locked) {
                primary_label = change_count > 0
                    ? ngettext ("Unlock, Discard %d Change and Remove", "Unlock, Discard %d Changes and Remove", (ulong) change_count).printf (change_count)
                    : _("Unlock and Remove");
            } else {
                primary_label = change_count > 0
                    ? ngettext ("Discard %d Change and Remove", "Discard %d Changes and Remove", (ulong) change_count).printf (change_count)
                    : _("Remove");
            }
            changes_text = change_count > 0
                ? ngettext ("%d uncommitted change", "%d uncommitted changes", (ulong) change_count).printf (change_count)
                : "";
            string? branch = target.info.branch;
            if (!loaded || branch == null || branch == "") {
                unpushed_text = "";
            } else if (unpushed_count == 0) {
                unpushed_text = upstream_label != ""
                    /* TRANSLATORS: %1$s is a branch, %2$s its remote branch (origin/x). */
                    ? _("No unpushed commits — %1$s is on %2$s").printf (branch, upstream_label)
                    : _("No unpushed commits — every commit on %s is on a remote").printf (branch);
            } else {
                unpushed_text = ngettext (
                    "%d commit only on this branch (not on any remote)",
                    "%d commits only on this branch (not on any remote)",
                    (ulong) unpushed_count
                ).printf (unpushed_count);
            }
        }

        /**
         * D8: stashes the worktree's changes (untracked files too), then reads it again, so
         * nothing is discarded. The stash list is shared by all worktrees.
         */
        public async OpOutcome? stash_changes () {
            var ops = session.operations;
            if (ops == null || change_count == 0 || target.is_missing) {
                return null;
            }
            /* TRANSLATORS: stash message; %s is the worktree's folder name. */
            string msg = _("Before removing worktree %s").printf (target.display_name);
            var outcome = target.is_current
                ? yield ops.stash_push (msg, true, false)
                : yield ops.worktree_stash (target.path, msg);
            if (outcome.ok) {
                yield load ();
            }
            return outcome;
        }

        /** Reads the worktree's changes and the branch's unpushed commits. */
        public async void load () {
            var c = lifetime;
            StatusSnapshot? status = null;
            if (target.is_current) {
                status = session.status;
            } else if (!target.is_missing) {
                try {
                    var info = yield session.backend.open (GLib.File.new_for_path (target.path), c);
                    try {
                        status = yield session.backend.status (info, new StatusOptions (), c);
                    } finally {
                        session.backend.close (info);
                    }
                } catch (GLib.Error e) {
                    GLib.debug ("worktree status skipped: %s", e.message);
                }
            }
            var list = new Gee.ArrayList<RemoveWorktreeFile> ();
            int total = 0;
            if (status != null) {
                foreach (var e in status.entries) {
                    if (e.worktree_status == FileStatus.IGNORED) {
                        continue;
                    }
                    total++;
                    if (list.size < MAX_FILES) {
                        list.add (new RemoveWorktreeFile (e.path, letter_for (e)));
                    }
                }
            }
            string? branch = target.info.branch;
            int unpushed = 0;
            if (branch != null && branch != "") {
                try {
                    unpushed = yield session.backend.count_unpushed (session.info, branch, c);
                } catch (GLib.Error e) {
                    GLib.debug ("unpushed count skipped: %s", e.message);
                }
            }
            if (c.is_cancelled ()) {
                return;
            }
            files.splice (0, files.get_n_items (), list.to_array ());
            change_count = total;
            more_count = total - list.size;
            unpushed_count = unpushed;
            loaded = true;
            update_options ();
        }

        private static string letter_for (StatusEntry e) {
            if (e.conflict != ConflictKind.NONE) {
                return "U";
            }
            FileStatus s = e.worktree_status != FileStatus.UNMODIFIED ? e.worktree_status : e.index_status;
            switch (s) {
                case FileStatus.UNTRACKED: return "?";
                case FileStatus.ADDED: return "A";
                case FileStatus.DELETED: return "D";
                case FileStatus.RENAMED: return "R";
                default: return "M";
            }
        }

        /**
         * Removes the worktree (unlocking it first, and forced when it has changes), then
         * deletes the branch and its remote branch when asked, in that order. `via` runs the
         * steps (the main worktree's operations once this window has moved away); defaults to
         * this session's. Stops at the first failure and returns it ({@link progress_message}
         * says what was done); calling again resumes there. A branch that is not fully merged
         * stops with {@link needs_branch_force}: call again with `force_branch` once the user
         * agrees, or {@link keep_branch}.
         */
        public async OpOutcome? remove (RepositoryOperations? via = null, bool force_branch = false) {
            var ops = via ?? session.operations;
            if (ops == null || target.is_main) {
                return null;
            }
            OpOutcome? last = null;
            string? branch = target.info.branch;
            if (stage == RemoveWorktreeStage.START) {
                if (target.is_locked) {
                    var un = yield ops.worktree_unlock (target.path);
                    if (!un.ok) {
                        return fail (un, _("Unlocking the worktree failed."));
                    }
                }
                last = yield ops.worktree_remove (target.path, change_count > 0);
                if (!last.ok) {
                    return fail (last, _("Removing the worktree failed."));
                }
                /* TRANSLATORS: %s is a worktree folder name. */
                done_steps.add (_("Removed worktree %s.").printf (target.display_name));
                stage = RemoveWorktreeStage.WORKTREE_REMOVED;
            }
            bool want_branch = delete_branch && can_delete_branch && branch != null;
            if (stage == RemoveWorktreeStage.WORKTREE_REMOVED) {
                if (want_branch) {
                    var del = yield ops.delete_branch (branch, force_branch, true);
                    if (!del.ok) {
                        if (del.error is GitError.NOT_FULLY_MERGED && !force_branch) {
                            needs_branch_force = true;
                            /* TRANSLATORS: %s is a branch name. */
                            return fail (del, _("Branch %s is not fully merged, so it was not deleted.").printf (branch));
                        }
                        return fail (del, _("Deleting branch %s failed.").printf (branch));
                    }
                    needs_branch_force = false;
                    done_steps.add (_("Deleted branch %s.").printf (branch));
                    last = del;
                }
                stage = RemoveWorktreeStage.BRANCH_DELETED;
            }
            if (stage == RemoveWorktreeStage.BRANCH_DELETED) {
                if (want_branch && delete_remote_branch && remote_name != null && remote_ref != null) {
                    var rdel = yield ops.push_delete (remote_name, remote_ref);
                    if (!rdel.ok) {
                        return fail (rdel, _("Deleting %s failed.").printf (upstream_label));
                    }
                    done_steps.add (_("Deleted %s.").printf (upstream_label));
                    last = rdel;
                }
                stage = RemoveWorktreeStage.DONE;
            }
            progress_message = string.joinv (" ", done_steps.to_array ());
            var refresh_session = ops.session ?? session;
            yield refresh_session.worktrees.refresh ();
            return last ?? new OpOutcome (OpOutcomeKind.OK, "Removed worktree");
        }

        /** After {@link needs_branch_force}: keeps the branch and finishes (the remote branch stays too). */
        public void keep_branch () {
            needs_branch_force = false;
            delete_branch = false;
            if (stage == RemoveWorktreeStage.WORKTREE_REMOVED) {
                stage = RemoveWorktreeStage.DONE;
            }
        }

        private OpOutcome fail (OpOutcome outcome, string what) {
            var parts = new Gee.ArrayList<string> ();
            parts.add_all (done_steps);
            parts.add (what);
            progress_message = string.joinv (" ", parts.to_array ());
            return outcome;
        }
    }
}
