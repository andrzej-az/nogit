using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One file of the working tree status (unstaged or staged list). */
    public class WorkingFileRow : GLib.Object {
        public StatusEntry entry { get; construct; }
        public bool staged { get; construct; }
        public uint position { get; set; }

        public string path { owned get { return entry.path; } }
        public string? old_path { owned get { return entry.orig_path; } }
        public string name { owned get { return GLib.Path.get_basename (entry.path); } }
        public string relative_dir {
            owned get {
                string dir = GLib.Path.get_dirname (entry.path);
                return dir == "." ? "." : dir;
            }
        }
        public string row_key { owned get { return (staged ? "S:" : "U:") + entry.path; } }
        public FileStatus status { get { return staged ? entry.index_status : entry.worktree_status; } }
        public bool is_conflict { get { return entry.conflict != ConflictKind.NONE; } }
        public bool is_untracked { get { return entry.worktree_status == FileStatus.UNTRACKED; } }

        /** "Modified", "Conflict", "Untracked", "Deleted", ... for unstaged rows; "Staged" for staged rows. */
        public string state_text {
            owned get {
                if (staged) {
                    return "Staged";
                }
                if (is_conflict) {
                    return "Conflict";
                }
                switch (entry.worktree_status) {
                    case FileStatus.UNTRACKED: return "Untracked";
                    case FileStatus.DELETED: return "Deleted";
                    case FileStatus.ADDED: return "Added";
                    case FileStatus.RENAMED: return "Renamed";
                    case FileStatus.TYPE_CHANGED: return "Type changed";
                    default: return "Modified";
                }
            }
        }

        public WorkingFileRow (StatusEntry entry, bool staged) {
            Object (entry: entry, staged: staged);
        }

        public bool same_file (WorkingFileRow? other) {
            return other != null && other.staged == staged && other.path == path;
        }
    }

    /** A directory with changes ("" is the repository root, which shows every file). */
    public class DirectoryRow : GLib.Object {
        public string path { get; construct; }
        public string label { get; construct; }

        public DirectoryRow (string path, string label) {
            Object (path: path, label: label);
        }
    }

    public enum DiscardOutcome {
        CANCELLED,
        DONE,
        NEEDS_PERMANENT_CONFIRM,
        FAILED
    }

    /**
     * Staging a conflicted file marks the conflict resolved. Refuse that while the file still
     * contains conflict markers so users resolve them in the Conflict Solver first.
     */
    public class ConflictMarkers : GLib.Object {
        /** Paths among `paths` whose working copy still has a "<<<<<<< " / ">>>>>>> " marker line. */
        public static async Gee.List<string> files_with_markers (RepositorySession session, Gee.Collection<string> paths) {
            var result = new Gee.ArrayList<string> ();
            foreach (string p in paths) {
                try {
                    var bytes = yield session.backend.read_blob (session.info, new BlobSpec (BlobKind.WORKTREE, p), null);
                    if (has_markers (bytes)) {
                        result.add (p);
                    }
                } catch (GLib.Error e) {
                    // Unreadable (deleted on one side): nothing to check.
                }
            }
            return result;
        }

        public static bool has_markers (GLib.Bytes bytes) {
            unowned uint8[] data = bytes.get_data ();
            bool line_start = true;
            for (int i = 0; i + 7 < data.length; i++) {
                if (line_start && (data[i] == '<' || data[i] == '>')) {
                    uint8 ch = data[i];
                    bool run = true;
                    for (int k = 1; k < 7; k++) {
                        if (data[i + k] != ch) {
                            run = false;
                            break;
                        }
                    }
                    if (run && (data[i + 7] == ' ' || data[i + 7] == '\n' || data[i + 7] == '\r')) {
                        return true;
                    }
                }
                line_start = data[i] == '\n';
            }
            return false;
        }

        public static string refusal_text (Gee.List<string> paths) {
            return "%s still %s conflict markers. Open them in the Conflict Solver to resolve them first: staging marks the conflict as resolved.\n\n%s".printf (
                paths.size == 1 ? GLib.Path.get_basename (paths[0]) : "%d files".printf (paths.size),
                paths.size == 1 ? "contains" : "contain",
                DiscardPreview.bullet_list (paths));
        }
    }

    /** Result of WorkingTreeViewModel.discard_selected / delete_refused. */
    public class DiscardResult : GLib.Object {
        public DiscardOutcome outcome { get; construct; }
        /** Files the trash refused (nothing was done to them). */
        public Gee.List<string> refused_paths { get; private set; }
        public string? message { get; construct; }
        /** The failure came from a repository operation, which already showed its own alert. */
        public bool already_reported { get; set; default = false; }

        public DiscardResult (DiscardOutcome outcome, Gee.List<string>? refused = null, string? message = null) {
            Object (outcome: outcome, message: message);
            var list = new Gee.ArrayList<string> ();
            if (refused != null) {
                list.add_all (refused);
            }
            refused_paths = list;
        }
    }

    /** Summary of the files affected by a pending discard action. */
    public class DiscardPreview : GLib.Object {
        public const int MAX_LISTED_PATHS = 10;

        public Gee.List<string> paths { get; private set; }
        public bool has_tracked { get; private set; }
        public bool has_untracked { get; private set; }
        public bool has_staged { get; private set; }

        public DiscardPreview (Gee.List<string> paths, bool has_tracked, bool has_untracked, bool has_staged) {
            this.paths = paths;
            this.has_tracked = has_tracked;
            this.has_untracked = has_untracked;
            this.has_staged = has_staged;
        }

        public string summary_body () {
            return bullet_list (paths);
        }

        /** "• a\n• b\n… and N more" (at most MAX_LISTED_PATHS names). */
        public static string bullet_list (Gee.List<string> paths) {
            var sb = new GLib.StringBuilder ();
            int limit = int.min (MAX_LISTED_PATHS, paths.size);
            for (int i = 0; i < limit; i++) {
                if (i > 0) {
                    sb.append_c ('\n');
                }
                sb.append ("• ");
                sb.append (paths.get (i));
            }
            if (paths.size > MAX_LISTED_PATHS) {
                sb.append_printf ("\n… and %d more", paths.size - MAX_LISTED_PATHS);
            }
            return sb.str;
        }
    }

    /**
     * Working Tree window: unstaged and staged files from the live repository status, a name
     * filter, multi-selection across lists (kept across refreshes), change counts, and
     * stage / unstage / discard commands.
     */
    public class WorkingTreeViewModel : RepositoryViewModel {
        /**
         * Rows per list. Longer lists are cut (`unstaged_hidden`, `staged_hidden` say how many
         * files are not listed): building thousands of rows would stall the window, and a list
         * that long is read through the filter anyway.
         */
        public const int MAX_LIST_ROWS = 200;

        public GLib.ListStore unstaged { get; private set; }
        public GLib.ListStore staged { get; private set; }
        public string filter_text { get; set; default = ""; }
        /** Directories with changes: the root first, then the others by path. */
        public GLib.ListStore directories { get; private set; }
        /** Shows only files in this directory and below ("" = all files). */
        public string directory { get; set; default = ""; }
        public WorkingFileRow? selected { get; set; }
        /** Selected row keys (`U:path` / `S:path`), preserved across status refreshes. */
        public Gee.Set<string> selection { get; private set; }
        public bool can_stage { get; private set; default = false; }
        public bool can_stage_all { get; private set; default = false; }
        public bool can_unstage { get; private set; default = false; }
        public bool can_discard { get; private set; default = false; }

        /** Distinct changed paths (a file changed in both index and work tree counts once). */
        public uint changed_count { get; private set; default = 0; }
        public uint staged_count { get; private set; default = 0; }
        /** "9 changed files", "1 changed file", "No changes". */
        public string summary_text { get; private set; default = ""; }
        /** Files left out of the lists by MAX_LIST_ROWS (after filtering). */
        public uint unstaged_hidden { get; private set; default = 0; }
        public uint staged_hidden { get; private set; default = 0; }
        /** "5500 files not listed (use the filter)", "" when everything is listed. */
        public string hidden_text { get; private set; default = ""; }

        public signal void selection_changed ();

        /** A command was refused before running (e.g. conflict markers); the view tells the user. */
        public signal void refused (string title, string message);

        /**
         * True while `unstaged` / `staged` are being replaced: views ignore the selection changes
         * their lists report meanwhile (the view model restores the selection right after).
         */
        public bool replacing_rows { get; private set; default = false; }

        public TrashService trash { get; private set; }
        private RepositoryOperations? ops = null;
        private StatusSnapshot? last_status = null;
        private string last_filter = "";
        private string last_dir = "";
        private bool has_built = false;
        private bool internal_selection_update = false;

        public WorkingTreeViewModel (RepositorySession session, TrashService? trash = null) {
            Object (session: session);
            if (trash != null) {
                this.trash = trash;
            }
        }

        construct {
            unstaged = new GLib.ListStore (typeof (WorkingFileRow));
            staged = new GLib.ListStore (typeof (WorkingFileRow));
            directories = new GLib.ListStore (typeof (DirectoryRow));
            selection = new Gee.HashSet<string> ();
            trash = session.trash_service ?? new GioTrashService ();
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
                busy = ops.busy;
            }
            notify["filter-text"].connect (on_filter_changed);
            notify["directory"].connect (on_filter_changed);
            notify["selected"].connect (on_selected_changed);
            sync_from_session ();
            update_can_flags ();
        }

        public override void dispose_vm () {
            if (ops != null) {
                ops.notify["busy"].disconnect (on_ops_busy_changed);
                ops = null;
            }
            base.dispose_vm ();
        }

        private void on_ops_busy_changed () {
            busy = ops != null && ops.busy;
            update_can_flags ();
        }

        private void on_selected_changed () {
            if (internal_selection_update) {
                return;
            }
            internal_selection_update = true;
            selection.clear ();
            if (selected != null) {
                selection.add (selected.row_key);
            }
            internal_selection_update = false;
            update_can_flags ();
            selection_changed ();
        }

        public void select_rows (Gee.Collection<WorkingFileRow> rows, WorkingFileRow? focus = null) {
            internal_selection_update = true;
            selection.clear ();
            WorkingFileRow? first = null;
            foreach (var r in rows) {
                if (first == null) {
                    first = r;
                }
                selection.add (r.row_key);
            }
            selected = focus ?? first;
            internal_selection_update = false;
            update_can_flags ();
            selection_changed ();
        }

        public Gee.List<WorkingFileRow> selected_rows () {
            var rows = new Gee.ArrayList<WorkingFileRow> ();
            if (selection.size > 0) {
                for (uint i = 0; i < unstaged.get_n_items (); i++) {
                    var r = (WorkingFileRow) unstaged.get_item (i);
                    if (selection.contains (r.row_key)) {
                        rows.add (r);
                    }
                }
                for (uint i = 0; i < staged.get_n_items (); i++) {
                    var r = (WorkingFileRow) staged.get_item (i);
                    if (selection.contains (r.row_key)) {
                        rows.add (r);
                    }
                }
            }
            if (rows.size == 0 && selected != null) {
                rows.add (selected);
            }
            return rows;
        }

        public async OpOutcome? stage_selected () {
            if (ops == null || busy) {
                return null;
            }
            var paths = collect_paths (false);
            if (paths.size == 0) {
                return null;
            }
            if (yield refuse_conflict_markers (paths)) {
                return null;
            }
            return yield ops.stage (paths);
        }

        public async OpOutcome? stage_all () {
            if (ops == null || busy) {
                return null;
            }
            var conflicted = new Gee.ArrayList<string> ();
            if (session.status != null) {
                foreach (var e in session.status.entries) {
                    if (e.conflict != ConflictKind.NONE) {
                        conflicted.add (e.path);
                    }
                }
            }
            if (conflicted.size > 0 && (yield refuse_conflict_markers (conflicted))) {
                return null;
            }
            return yield ops.stage_all ();
        }

        /* True (and `refused` emitted) when any of the conflicted `paths` still has markers. */
        private async bool refuse_conflict_markers (Gee.List<string> paths) {
            var conflicted = new Gee.ArrayList<string> ();
            if (session.status != null) {
                var wanted = new Gee.HashSet<string> ();
                wanted.add_all (paths);
                foreach (var e in session.status.entries) {
                    if (e.conflict != ConflictKind.NONE && wanted.contains (e.path)) {
                        conflicted.add (e.path);
                    }
                }
            }
            if (conflicted.size == 0) {
                return false;
            }
            var marked = yield ConflictMarkers.files_with_markers (session, conflicted);
            if (marked.size == 0) {
                return false;   // resolved by hand: staging marks it resolved, as in git
            }
            refused ("Conflicts Not Resolved", ConflictMarkers.refusal_text (marked));
            return true;
        }

        public async OpOutcome? unstage_selected () {
            if (ops == null || busy) {
                return null;
            }
            var paths = collect_paths (true);
            if (paths.size == 0) {
                return null;
            }
            return yield ops.unstage (paths);
        }

        public async OpOutcome? toggle_row (WorkingFileRow row) {
            if (ops == null || busy) {
                return null;
            }
            var paths = new Gee.ArrayList<string> ();
            paths.add (row.path);
            if (row.old_path != null && row.old_path != "" && row.old_path != row.path) {
                paths.add (row.old_path);
            }
            if (row.staged) {
                return yield ops.unstage (paths);
            }
            if (yield refuse_conflict_markers (paths)) {
                return null;
            }
            return yield ops.stage (paths);
        }

        /**
         * Moves the selected files to the trash (Local Files "Delete"; the view has asked first).
         * Tracked files then show as deleted changes and can be restored with Discard.
         */
        public async DiscardResult trash_selected (bool confirmed) {
            if (!confirmed || busy) {
                return new DiscardResult (DiscardOutcome.CANCELLED);
            }
            var paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (var r in selected_rows ()) {
                if (r.entry.worktree_status != FileStatus.DELETED && seen.add (r.path)) {
                    paths.add (r.path);
                }
            }
            if (paths.size == 0) {
                return new DiscardResult (DiscardOutcome.CANCELLED);
            }
            var refused_list = new Gee.ArrayList<string> ();
            string? failure = yield trash_paths (paths, refused_list);
            yield refresh_status_if_open ();
            if (failure != null) {
                return fail (failure, refused_list);
            }
            if (refused_list.size > 0) {
                return new DiscardResult (DiscardOutcome.NEEDS_PERMANENT_CONFIRM, refused_list);
            }
            error_message = null;
            return new DiscardResult (DiscardOutcome.DONE);
        }

        public DiscardPreview? describe_discard () {
            var rows = selected_rows ();
            if (rows.size == 0) {
                return null;
            }
            var paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            bool has_tracked = false;
            bool has_untracked = false;
            bool has_staged = false;
            foreach (var r in rows) {
                if (seen.add (r.path)) {
                    paths.add (r.path);
                }
                if (r.is_untracked) {
                    has_untracked = true;
                } else {
                    has_tracked = true;
                }
                if (r.staged || r.entry.staged) {
                    has_staged = true;
                }
            }
            return new DiscardPreview (paths, has_tracked, has_untracked, has_staged);
        }

        /**
         * Discards the selected files (the view has asked first). Untracked files, and files that
         * were staged but not in HEAD, go to the trash one by one; files the trash refuses are not
         * touched and come back in `refused_paths` (NEEDS_PERMANENT_CONFIRM) so the view can ask
         * about exactly those, then call delete_refused (). Failures also set `error_message`.
         */
        public async DiscardResult discard_selected (bool confirmed, bool include_staged = false) {
            if (!confirmed) {
                return new DiscardResult (DiscardOutcome.CANCELLED);
            }
            if (busy) {
                return new DiscardResult (DiscardOutcome.CANCELLED, null, "Another operation is running");
            }
            var rows = selected_rows ();
            if (rows.size == 0) {
                return new DiscardResult (DiscardOutcome.CANCELLED);
            }

            var untracked_paths = new Gee.ArrayList<string> ();
            var tracked_paths = new Gee.ArrayList<string> ();
            var seen_untracked = new Gee.HashSet<string> ();
            var seen_tracked = new Gee.HashSet<string> ();
            foreach (var r in rows) {
                if (r.is_untracked) {
                    if (seen_untracked.add (r.path)) {
                        untracked_paths.add (r.path);
                    }
                } else {
                    if (seen_tracked.add (r.path)) {
                        tracked_paths.add (r.path);
                    }
                    if (include_staged && r.old_path != null && r.old_path != "" && seen_tracked.add (r.old_path)) {
                        tracked_paths.add (r.old_path);
                    }
                }
            }

            var refused = new Gee.ArrayList<string> ();
            string? failure = yield trash_paths (untracked_paths, refused);
            if (failure != null) {
                return fail (failure, refused);
            }

            bool trashed_anything = untracked_paths.size > refused.size;
            if (tracked_paths.size > 0) {
                if (ops == null) {
                    return fail ("Repository operations are not available", refused);
                }
                var outcome = yield ops.discard (tracked_paths, include_staged);
                if (!outcome.ok) {
                    // The operation already reported its own failure (alert); keep it here too.
                    error_message = outcome.error != null ? outcome.error.message : "Discard failed";
                    var reported = new DiscardResult (DiscardOutcome.FAILED, refused, error_message);
                    reported.already_reported = true;
                    return reported;
                }
                if (outcome.paths_left_untracked != null && outcome.paths_left_untracked.size > 0) {
                    failure = yield trash_paths (outcome.paths_left_untracked, refused);
                    if (failure != null) {
                        return fail (failure, refused);
                    }
                    trashed_anything = true;
                }
            }

            if (trashed_anything && !session.closed) {
                yield session.refresh_now (RefreshScope.STATUS);   // the trash is not a git operation
            }
            if (refused.size > 0) {
                return new DiscardResult (DiscardOutcome.NEEDS_PERMANENT_CONFIRM, refused);
            }
            error_message = null;
            return new DiscardResult (DiscardOutcome.DONE);
        }

        /** Permanently deletes `paths` (repository-relative), only after the user agreed. */
        public async DiscardResult delete_refused (Gee.List<string> paths) {
            var work_tree = session.info.work_tree;
            if (work_tree == null || paths.size == 0) {
                return new DiscardResult (DiscardOutcome.CANCELLED);
            }
            foreach (string rel in paths) {
                try {
                    yield trash.delete_permanently (work_tree.get_child (rel));
                } catch (GLib.Error e) {
                    yield refresh_status_if_open ();
                    return fail ("Could not delete %s: %s".printf (rel, e.message), null);
                }
            }
            yield refresh_status_if_open ();
            error_message = null;
            return new DiscardResult (DiscardOutcome.DONE);
        }

        private async void refresh_status_if_open () {
            if (!session.closed) {
                yield session.refresh_now (RefreshScope.STATUS);
            }
        }

        private DiscardResult fail (string message, Gee.List<string>? refused) {
            error_message = message;
            return new DiscardResult (DiscardOutcome.FAILED, refused, message);
        }

        /*
         * Moves each path to the trash; paths the trash refuses (no trash on that filesystem) are
         * added to `refused` and left alone. Returns an error message for any other failure.
         */
        private async string? trash_paths (Gee.List<string> rel_paths, Gee.List<string> refused) {
            var work_tree = session.info.work_tree;
            if (work_tree == null) {
                return null;
            }
            foreach (string rel in rel_paths) {
                try {
                    yield trash.trash (work_tree.get_child (rel));
                } catch (GLib.IOError.NOT_SUPPORTED e) {
                    refused.add (rel);
                } catch (GLib.Error e) {
                    return "Could not move %s to the trash: %s".printf (rel, e.message);
                }
            }
            return null;
        }

        private Gee.List<string> collect_paths (bool want_staged) {
            var paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (var r in selected_rows ()) {
                if (r.staged == want_staged) {
                    if (seen.add (r.path)) {
                        paths.add (r.path);
                    }
                    if (r.old_path != null && r.old_path != "" && seen.add (r.old_path)) {
                        paths.add (r.old_path);
                    }
                }
            }
            return paths;
        }

        private void update_can_flags () {
            if (busy) {
                can_stage = false;
                can_stage_all = false;
                can_unstage = false;
                can_discard = false;
                return;
            }
            bool has_u = false;
            bool has_s = false;
            var rows = selected_rows ();
            foreach (var r in rows) {
                if (r.staged) {
                    has_s = true;
                } else {
                    has_u = true;
                }
            }
            can_stage = has_u;
            can_unstage = has_s;
            can_discard = rows.size > 0;
            can_stage_all = unstaged.get_n_items () > 0 || unstaged_hidden > 0;
        }

        protected override void on_status_changed () {
            rebuild ();
        }

        private void on_filter_changed () {
            rebuild ();
        }

        private void rebuild () {
            var status = session.status;
            // A refresh without changes (the watcher fires often) must not rebuild every row.
            bool same_status = (status == last_status)
                || (status != null && last_status != null && status.equal_to (last_status));
            if (has_built && same_status && filter_text == last_filter && directory == last_dir) {
                return;
            }
            has_built = true;
            last_status = status;
            last_filter = filter_text;
            last_dir = directory;
            string needle = filter_text.strip ().casefold ();
            var keep = selected;
            var keep_keys = new Gee.HashSet<string> ();
            keep_keys.add_all (selection);
            var unstaged_items = new Gee.ArrayList<GLib.Object> ();
            var staged_items = new Gee.ArrayList<GLib.Object> ();
            WorkingFileRow? reselect = null;
            WorkingFileRow? first_matching_selection = null;
            var surviving_keys = new Gee.HashSet<string> ();
            uint changed = 0;
            uint staged_n = 0;
            var dirs = new Gee.TreeSet<string> ();
            var seen_dirs = new Gee.HashSet<string> ();
            string? prev_dir = null;
            uint unstaged_cut = 0;
            uint staged_cut = 0;
            string dir_prefix = directory == "" ? "" : directory + "/";
            if (status != null) {
                foreach (var e in status.entries) {
                    if (e.worktree_status == FileStatus.IGNORED) {
                        continue;
                    }
                    bool in_worktree = e.unstaged || e.conflict != ConflictKind.NONE;
                    bool in_index = e.staged && e.conflict == ConflictKind.NONE;
                    if (in_worktree || in_index) {
                        changed++;
                        int slash = e.path.last_index_of_char ('/');
                        if (slash > 0) {
                            if (prev_dir == null || prev_dir.length != slash || !e.path.has_prefix (prev_dir)) {
                                string dir = e.path.substring (0, slash);
                                prev_dir = dir;
                                if (seen_dirs.add (dir)) {
                                    dirs.add (dir);
                                }
                            }
                        }
                    }
                    if (in_index) {
                        staged_n++;
                    }
                    if (needle != "" && !(needle in e.path.casefold ())) {
                        continue;
                    }
                    if (dir_prefix != "" && !e.path.has_prefix (dir_prefix)) {
                        continue;
                    }
                    if (in_worktree) {
                        if (unstaged_items.size >= MAX_LIST_ROWS) {
                            unstaged_cut++;
                        } else {
                            var row = new WorkingFileRow (e, false);
                            row.position = (uint) unstaged_items.size;
                            unstaged_items.add (row);
                            if (row.same_file (keep)) {
                                reselect = row;
                            }
                            if (keep_keys.contains (row.row_key)) {
                                surviving_keys.add (row.row_key);
                                if (first_matching_selection == null) {
                                    first_matching_selection = row;
                                }
                            }
                        }
                    }
                    if (in_index) {
                        if (staged_items.size >= MAX_LIST_ROWS) {
                            staged_cut++;
                        } else {
                            var row = new WorkingFileRow (e, true);
                            row.position = (uint) staged_items.size;
                            staged_items.add (row);
                            if (row.same_file (keep)) {
                                reselect = row;
                            }
                            if (keep_keys.contains (row.row_key)) {
                                surviving_keys.add (row.row_key);
                                if (first_matching_selection == null) {
                                    first_matching_selection = row;
                                }
                            }
                        }
                    }
                }
            }
            update_directories (dirs);
            // Bound lists unselect the rows being replaced; that is not the user's selection.
            replacing_rows = true;
            unstaged.splice (0, unstaged.get_n_items (), unstaged_items.to_array ());
            staged.splice (0, staged.get_n_items (), staged_items.to_array ());
            replacing_rows = false;
            changed_count = changed;
            staged_count = staged_n;
            unstaged_hidden = unstaged_cut;
            staged_hidden = staged_cut;
            uint cut = unstaged_cut + staged_cut;
            hidden_text = cut == 0 ? "" : "%u %s not listed (use the filter)".printf (cut, cut == 1 ? "file" : "files");
            summary_text = changed == 0 ? "No changes"
                : (changed == 1 ? "1 changed file" : "%u changed files".printf (changed));
            if (reselect == null) {
                reselect = first_matching_selection;
            }
            if (reselect == null) {
                if (unstaged_items.size > 0) {
                    reselect = (WorkingFileRow) unstaged_items.get (0);
                } else if (staged_items.size > 0) {
                    reselect = (WorkingFileRow) staged_items.get (0);
                }
            }
            internal_selection_update = true;
            selection.clear ();
            if (surviving_keys.size > 0) {
                selection.add_all (surviving_keys);
            } else if (reselect != null) {
                selection.add (reselect.row_key);
            }
            selected = reselect;
            internal_selection_update = false;
            update_can_flags ();
            selection_changed ();
        }

        /* Replaced only when the set of directories changes, so a list selection survives refreshes. */
        private void update_directories (Gee.SortedSet<string> dirs) {
            var items = new Gee.ArrayList<GLib.Object> ();
            items.add (new DirectoryRow ("", ". (%s)".printf (repo_name ())));
            foreach (string d in dirs) {
                items.add (new DirectoryRow (d, d));
            }
            bool same = items.size == directories.get_n_items ();
            for (int i = 0; same && i < items.size; i++) {
                same = ((DirectoryRow) items.get (i)).path == ((DirectoryRow) directories.get_item (i)).path;
            }
            if (!same) {
                directories.splice (0, directories.get_n_items (), items.to_array ());
            }
        }

        private string repo_name () {
            var dir = session.info.work_tree ?? session.info.git_dir;
            return dir.get_basename () ?? "";
        }
    }
}
