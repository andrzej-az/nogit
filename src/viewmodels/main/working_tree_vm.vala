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
        public bool is_submodule { get { return entry.is_submodule; } }
        public bool is_out_of_sync {
            get { return entry.is_submodule && !staged && entry.submodule_flags != null && entry.submodule_flags.new_commits; }
        }

        /** "Modified", "Conflict", "Untracked", "Deleted", ... for unstaged rows; "Staged" for staged rows. */
        public string state_text {
            owned get {
                if (staged) {
                    return _("Staged");
                }
                if (is_conflict) {
                    return _("Conflict");
                }
                if (entry.is_submodule) {
                    if (entry.worktree_status == FileStatus.UNTRACKED) {
                        return _("Untracked");
                    }
                    if (entry.worktree_status == FileStatus.DELETED) {
                        return _("Deleted");
                    }
                    if (entry.submodule_flags != null && entry.submodule_flags.any) {
                        var parts = new Gee.ArrayList<string> ();
                        if (entry.submodule_flags.new_commits) {
                            parts.add (_("new commits"));
                        }
                        if (entry.submodule_flags.modified) {
                            parts.add (_("modified content"));
                        }
                        if (entry.submodule_flags.untracked) {
                            parts.add (_("untracked content"));
                        }
                        return string.joinv (", ", parts.to_array ());
                    }
                }
                switch (entry.worktree_status) {
                    case FileStatus.UNTRACKED: return _("Untracked");
                    case FileStatus.DELETED: return _("Deleted");
                    case FileStatus.ADDED: return _("Added");
                    case FileStatus.RENAMED: return _("Renamed");
                    case FileStatus.TYPE_CHANGED: return _("Type changed");
                    default: return _("Modified");
                }
            }
        }

        public WorkingFileRow (StatusEntry entry, bool staged) {
            Object (entry: entry, staged: staged);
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
            /* TRANSLATORS: First %s is filename (1 file) or count string; second %s is bullet list of paths. */
            return ngettext (
                "%s still contains conflict markers. Open them in the Conflict Solver to resolve them first: staging marks the conflict as resolved.\n\n%s",
                "%s still contain conflict markers. Open them in the Conflict Solver to resolve them first: staging marks the conflict as resolved.\n\n%s",
                (ulong) paths.size
            ).printf (
                paths.size == 1
                    ? GLib.Path.get_basename (paths[0])
                    : ngettext ("%d file", "%d files", (ulong) paths.size).printf (paths.size),
                DiscardPreview.bullet_list (paths)
            );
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
        public Gee.List<string> submodule_paths { get; private set; }
        public bool has_tracked { get; private set; }
        public bool has_untracked { get; private set; }
        public bool has_staged { get; private set; }
        public bool has_submodules { get { return submodule_paths.size > 0; } }
        public bool has_regular_files { get { return paths.size > submodule_paths.size; } }

        public DiscardPreview (
            Gee.List<string> paths,
            bool has_tracked,
            bool has_untracked,
            bool has_staged,
            Gee.List<string>? submodule_paths = null
        ) {
            this.paths = paths;
            this.has_tracked = has_tracked;
            this.has_untracked = has_untracked;
            this.has_staged = has_staged;
            this.submodule_paths = submodule_paths ?? new Gee.ArrayList<string> ();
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
     * Lazy {@link GLib.ListModel} backing Working Tree unstaged/staged lists. Holds the
     * {@link StatusEntry} array and instantiates {@link WorkingFileRow} GObjects on demand for
     * visible viewport rows, avoiding 50,000+ upfront object allocations on large working trees.
     */
    public class StatusRowStore : GLib.Object, GLib.ListModel {
        private const uint SYNC_LIMIT = 500;
        private const uint INITIAL_CHUNK = 40;
        private const uint WARM_THRESHOLD = 240;
        private const uint CHUNK_SIZE = 200;
        private const uint SHRINK_TARGET = 200;

        public bool staged { get; construct; }
        public bool batch_applying { get; private set; default = false; }
        private StatusEntry[] entries = {};
        private WorkingFileRow?[] slots = {};
        private uint visible_len = 0;
        private uint idle_id = 0;
        private uint generation = 0;
        private StatusEntry[] pending_entries = {};
        private WorkingFileRow?[] pending_slots = {};
        private bool transition_pending = false;
        private bool shrinking = false;
        private bool swapped = false;

        public signal void streaming_finished ();

        public StatusRowStore (bool staged) {
            Object (staged: staged);
        }

        public GLib.Type get_item_type () {
            return typeof (WorkingFileRow);
        }

        public uint get_n_items () {
            return visible_len;
        }

        public GLib.Object? get_item (uint position) {
            if (position >= visible_len) {
                return null;
            }
            var cached = slots[position];
            if (cached != null) {
                return cached;
            }
            var row = new WorkingFileRow (entries[position], staged);
            row.position = position;
            slots[position] = row;
            return row;
        }

        /**
         * The row at `position` of the list this store is converging to (the pending entries
         * while a chunked replace is shrinking or streaming), even if it isn't visible yet. The
         * same object is what {@link get_item} returns once the row streams in.
         */
        public WorkingFileRow? target_row (uint position) {
            if (transition_pending) {
                if (position >= pending_entries.length) {
                    return null;
                }
                if (pending_slots[position] == null) {
                    var row = new WorkingFileRow (pending_entries[position], staged);
                    row.position = position;
                    pending_slots[position] = row;
                }
                return pending_slots[position];
            }
            if (position >= entries.length) {
                return null;
            }
            if (slots[position] == null) {
                var row = new WorkingFileRow (entries[position], staged);
                row.position = position;
                slots[position] = row;
            }
            return slots[position];
        }

        /** Row count of the list this store is converging to (see {@link target_row}). */
        public uint target_count () {
            return transition_pending ? pending_entries.length : entries.length;
        }

        public void cancel () {
            generation++;
            if (idle_id != 0) {
                GLib.Source.remove (idle_id);
                idle_id = 0;
            }
            pending_entries = {};
            pending_slots = {};
            transition_pending = false;
            shrinking = false;
            swapped = false;
        }

        public void replace (owned StatusEntry[] next) {
            cancel ();
            uint old_n = visible_len;
            uint new_n = next.length;
            if (old_n <= SYNC_LIMIT && new_n <= SYNC_LIMIT) {
                entries = (owned) next;
                slots = new WorkingFileRow?[new_n];
                visible_len = new_n;
                if (old_n > 0 || new_n > 0) {
                    emit_items_changed (0, old_n, new_n);
                }
                return;
            }
            pending_entries = (owned) next;
            pending_slots = new WorkingFileRow?[pending_entries.length];
            transition_pending = true;
            shrinking = (visible_len > SHRINK_TARGET);
            swapped = false;
            uint gen = generation;
            if (!step_chunk ()) {
                return;
            }
            int prio = GLib.Priority.DEFAULT_IDLE + (staged ? 6 : 4);
            idle_id = GLib.Idle.add_full (prio, () => {
                if (gen != generation) {
                    return GLib.Source.REMOVE;
                }
                bool more = step_chunk ();
                if (!more) {
                    idle_id = 0;
                    streaming_finished ();
                    return GLib.Source.REMOVE;
                }
                return GLib.Source.CONTINUE;
            });
        }

        private void emit_items_changed (uint pos, uint removed, uint added) {
            batch_applying = true;
            items_changed (pos, removed, added);
            batch_applying = false;
        }

        private bool step_chunk () {
            if (shrinking) {
                if (visible_len > SHRINK_TARGET) {
                    uint rem = uint.min (visible_len - SHRINK_TARGET, CHUNK_SIZE);
                    uint pos = visible_len - rem;
                    visible_len = pos;
                    emit_items_changed (pos, rem, 0);
                    return true;
                }
                shrinking = false;
            }
            if (!swapped) {
                swapped = true;
                uint old_n = visible_len;
                entries = (owned) pending_entries;
                pending_entries = {};
                slots = (owned) pending_slots;   // rows handed out by target_row () stay the same objects
                pending_slots = {};
                transition_pending = false;
                uint first_n = uint.min (entries.length, INITIAL_CHUNK);
                visible_len = first_n;
                if (old_n > 0 || first_n > 0) {
                    emit_items_changed (0, old_n, first_n);
                }
                return visible_len < entries.length;
            }
            if (visible_len < entries.length) {
                uint step = (visible_len < WARM_THRESHOLD) ? INITIAL_CHUNK : CHUNK_SIZE;
                uint add_n = uint.min (entries.length - visible_len, step);
                uint pos = visible_len;
                visible_len += add_n;
                emit_items_changed (pos, 0, add_n);
                return visible_len < entries.length;
            }
            return false;
        }

        /** Visible positions whose row key is in `keys`, optionally limited to [from, to). */
        public uint[] matching_positions (Gee.Set<string> keys, uint from = 0, uint to = uint.MAX) {
            var pos = new Gee.ArrayList<uint> ();
            if (keys.size == 0) {
                return {};
            }
            string pfx = staged ? "S:" : "U:";
            uint end = uint.min (to, visible_len);
            for (uint i = from; i < end; i++) {
                if (keys.contains (pfx + entries[i].path)) {
                    pos.add (i);
                }
            }
            uint[] res = new uint[pos.size];
            for (int i = 0; i < pos.size; i++) {
                res[i] = pos.get (i);
            }
            return res;
        }

        /**
         * Rows of the target list (see {@link target_row}) whose key is in `keys`, including rows
         * that are still streaming in, so commands act on exactly the selected files.
         */
        public void collect_matching (Gee.Set<string> keys, Gee.List<WorkingFileRow> out_rows) {
            if (keys.size == 0) {
                return;
            }
            string pfx = staged ? "S:" : "U:";
            uint n = target_count ();
            for (uint i = 0; i < n; i++) {
                unowned StatusEntry e = transition_pending ? pending_entries[i] : entries[i];
                if (keys.contains (pfx + e.path)) {
                    var r = target_row (i);
                    if (r != null) {
                        out_rows.add (r);
                    }
                }
            }
        }
    }

    /**
     * Working Tree window: unstaged and staged files from the live repository status, a name
     * filter, multi-selection across lists (kept across refreshes), change counts, and
     * stage / unstage / discard commands.
     */
    /** What {@link WorkingTreeViewModel.selected_text} copies for each selected file. */
    public enum SelectedTextKind {
        NAME,
        RELATIVE_PATH,
        ABSOLUTE_PATH
    }

    /** How Ignore writes the selected files into `.gitignore`. */
    public enum IgnoreMode {
        /** `/dir/file.ext`: just this file. */
        PATH,
        /** `file.ext`: this name in any folder. */
        NAME,
        /** `*.ext`: every file with this extension. */
        EXTENSION
    }

    public class WorkingTreeViewModel : RepositoryViewModel {
        public StatusRowStore unstaged { get; private set; }
        public StatusRowStore staged { get; private set; }
        public string filter_text { get; set; default = ""; }
        public bool regex_filter { get; set; default = false; }
        /** True while `regex_filter` is on and the filter text does not compile; it then matches as plain text. */
        public bool filter_regex_invalid { get; private set; default = false; }
        public bool show_modified { get; set; default = true; }
        public bool show_added { get; set; default = true; }
        public bool show_removed { get; set; default = true; }
        public bool show_untracked { get; set; default = true; }
        public bool show_conflicts { get; set; default = true; }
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

        private bool _replacing_rows = false;
        /**
         * True while `unstaged` / `staged` are being replaced: views ignore the selection changes
         * their lists report meanwhile (the view model restores the selection right after).
         */
        public bool replacing_rows {
            get {
                return _replacing_rows
                    || (unstaged != null && unstaged.batch_applying)
                    || (staged != null && staged.batch_applying);
            }
        }

        public TrashService trash { get; private set; }
        private RepositoryOperations? ops = null;
        private StatusSnapshot? last_status = null;
        private string last_filter = "";
        private string last_dir = "";
        private uint last_filter_mask = 0;
        private bool has_built = false;
        private bool internal_selection_update = false;

        public WorkingTreeViewModel (RepositorySession session, TrashService? trash = null) {
            Object (session: session);
            if (trash != null) {
                this.trash = trash;
            }
        }

        construct {
            unstaged = new StatusRowStore (false);
            staged = new StatusRowStore (true);
            directories = new GLib.ListStore (typeof (DirectoryRow));
            selection = new Gee.HashSet<string> ();
            trash = session.trash_service ?? new GioTrashService ();
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
                busy = ops.busy;
            }
            notify["filter-text"].connect (on_filter_changed);
            notify["regex-filter"].connect (on_filter_changed);
            notify["show-modified"].connect (on_filter_changed);
            notify["show-added"].connect (on_filter_changed);
            notify["show-removed"].connect (on_filter_changed);
            notify["show-untracked"].connect (on_filter_changed);
            notify["show-conflicts"].connect (on_filter_changed);
            notify["directory"].connect (on_filter_changed);
            notify["selected"].connect (on_selected_changed);
            sync_from_session ();
            update_can_flags ();
        }

        public override void dispose_vm () {
            if (unstaged != null) {
                unstaged.cancel ();
            }
            if (staged != null) {
                staged.cancel ();
            }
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
            if (selection.size == 1 && selected != null && selection.contains (selected.row_key)) {
                rows.add (selected);
                return rows;
            }
            if (selection.size > 0) {
                unstaged.collect_matching (selection, rows);
                staged.collect_matching (selection, rows);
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
            var sub_paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            var seen_subs = new Gee.HashSet<string> ();
            bool has_tracked = false;
            bool has_untracked = false;
            bool has_staged = false;
            foreach (var r in rows) {
                if (seen.add (r.path)) {
                    paths.add (r.path);
                }
                if (r.is_submodule && seen_subs.add (r.path)) {
                    sub_paths.add (r.path);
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
            return new DiscardPreview (paths, has_tracked, has_untracked, has_staged, sub_paths);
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

        /** The one selected row, or null when none or several are selected. */
        public WorkingFileRow? single_selected () {
            var rows = selected_rows ();
            return rows.size == 1 ? rows.get (0) : null;
        }

        /** Absolute path of a repository-relative `path` (null in a bare repository). */
        public string? absolute_path (string path) {
            var root = session.info.work_tree;
            return root != null ? root.resolve_relative_path (path).get_path () : null;
        }

        /** The selected files' names, paths or absolute paths, one per line (each file once). */
        public string selected_text (SelectedTextKind kind) {
            var sb = new GLib.StringBuilder ();
            var seen = new Gee.HashSet<string> ();
            foreach (var r in selected_rows ()) {
                if (!seen.add (r.path)) {
                    continue;
                }
                string line;
                switch (kind) {
                    case SelectedTextKind.NAME:
                        line = r.name;
                        break;
                    case SelectedTextKind.ABSOLUTE_PATH:
                        line = absolute_path (r.path) ?? r.path;
                        break;
                    default:
                        line = r.path;
                        break;
                }
                if (sb.len > 0) {
                    sb.append_c ('\n');
                }
                sb.append (line);
            }
            return sb.str;
        }

        /** Why `name` cannot be the new name of the file at `path` (null when it can). */
        public static string? validate_new_name (string path, string name) {
            string n = name.strip ();
            if (n == "") {
                return _("Enter a name.");
            }
            if ("/" in n || "\\" in n) {
                return _("A name cannot contain a slash.");
            }
            if (n == "." || n == ".." || n == ".git") {
                return _("This name is not allowed.");
            }
            if (n == GLib.Path.get_basename (path)) {
                return _("The name has not changed.");
            }
            return null;
        }

        /** Renames the one selected file to `new_name` in the same folder. */
        public async OpOutcome? rename_selected (string new_name) {
            var row = single_selected ();
            if (ops == null || busy || row == null || validate_new_name (row.path, new_name) != null) {
                return null;
            }
            string dir = GLib.Path.get_dirname (row.path);
            string to = (dir == "." || dir == "") ? new_name.strip () : dir + "/" + new_name.strip ();
            return yield ops.move_path (row.path, to);
        }

        /** Tracked selected paths `git rm` can remove (no untracked files, no submodules). */
        public Gee.List<string> removable_paths () {
            var paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (var r in selected_rows ()) {
                if (r.is_untracked || r.is_submodule) {
                    return new Gee.ArrayList<string> ();
                }
                if (seen.add (r.path)) {
                    paths.add (r.path);
                }
            }
            return paths;
        }

        /** Removes the selected tracked files from version control (`keep_files`: leave them on disk). */
        public async OpOutcome? remove_selected (bool keep_files) {
            var paths = removable_paths ();
            if (ops == null || busy || paths.size == 0) {
                return null;
            }
            return yield ops.remove_paths (paths, keep_files);
        }

        /** Stashes the selected files' changes; untracked files are included when selected. */
        public async OpOutcome? stash_selected (string? message) {
            if (ops == null || busy) {
                return null;
            }
            var paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            bool untracked = false;
            foreach (var r in selected_rows ()) {
                if (r.is_submodule) {
                    continue;
                }
                untracked = untracked || r.is_untracked;
                if (seen.add (r.path)) {
                    paths.add (r.path);
                }
                if (r.old_path != null && r.old_path != "" && seen.add (r.old_path)) {
                    paths.add (r.old_path);
                }
            }
            if (paths.size == 0) {
                return null;
            }
            string? msg = (message != null && message.strip () != "") ? message.strip () : null;
            return yield ops.stash_push_paths (msg, paths, untracked);
        }

        /** True when every selected row is an untracked file (what Ignore works on). */
        public bool selection_all_untracked () {
            var rows = selected_rows ();
            if (rows.size == 0) {
                return false;
            }
            foreach (var r in rows) {
                if (!r.is_untracked) {
                    return false;
                }
            }
            return true;
        }

        /**
         * `.gitignore` lines that ignore `paths`: by name anywhere, by exact path from the
         * repository root, or by extension (files without an extension are ignored by path).
         */
        public static Gee.List<string> ignore_patterns (Gee.List<string> paths, IgnoreMode mode) {
            var lines = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (string p in paths) {
                string clean = p.has_suffix ("/") ? p.substring (0, p.length - 1) : p;
                string name = GLib.Path.get_basename (clean);
                string line;
                switch (mode) {
                    case IgnoreMode.NAME:
                        line = escape_ignore (name);
                        break;
                    case IgnoreMode.EXTENSION:
                        int dot = name.last_index_of_char ('.');
                        line = (dot > 0 && dot < name.length - 1)
                            ? "*" + escape_ignore (name.substring (dot))
                            : escape_ignore ("/" + clean);
                        break;
                    default:
                        line = escape_ignore ("/" + clean);
                        break;
                }
                if (seen.add (line)) {
                    lines.add (line);
                }
            }
            return lines;
        }

        /* Escapes the characters gitignore treats as special so `s` matches literally. */
        private static string escape_ignore (string s) {
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < s.length; i++) {
                char ch = s[i];
                bool lead = (i == 0) && (ch == '#' || ch == '!');
                if (lead || ch == '*' || ch == '?' || ch == '[' || ch == '\\') {
                    sb.append_c ('\\');
                }
                sb.append_c (ch);
            }
            string r = sb.str;
            if (r.has_suffix (" ")) {
                r = r.substring (0, r.length - 1) + "\\ ";
            }
            return r;
        }

        /** Appends ignore patterns for the selected untracked files to the root `.gitignore`. */
        public async bool ignore_selected (IgnoreMode mode) throws GLib.Error {
            var root = session.info.work_tree;
            if (root == null || !selection_all_untracked ()) {
                return false;
            }
            var paths = new Gee.ArrayList<string> ();
            foreach (var r in selected_rows ()) {
                paths.add (r.path);
            }
            var lines = ignore_patterns (paths, mode);
            var file = root.get_child (".gitignore");
            string existing = "";
            if (file.query_exists ()) {
                uint8[] data;
                yield file.load_contents_async (null, out data, null);
                existing = (string) data;
            }
            var present = new Gee.HashSet<string> ();
            foreach (unowned string l in existing.split ("\n")) {
                present.add (l.strip ());
            }
            var sb = new GLib.StringBuilder (existing);
            if (existing != "" && !existing.has_suffix ("\n")) {
                sb.append_c ('\n');
            }
            int added = 0;
            foreach (string l in lines) {
                if (present.add (l)) {
                    sb.append (l);
                    sb.append_c ('\n');
                    added++;
                }
            }
            if (added > 0) {
                yield file.replace_contents_async (sb.data, null, false, GLib.FileCreateFlags.NONE, null, null);
            }
            yield session.refresh_now (RefreshScope.STATUS);
            return true;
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

        private uint filter_flags_mask () {
            uint mask = 0;
            if (regex_filter) mask |= 1 << 0;
            if (show_modified) mask |= 1 << 1;
            if (show_added) mask |= 1 << 2;
            if (show_removed) mask |= 1 << 3;
            if (show_untracked) mask |= 1 << 4;
            if (show_conflicts) mask |= 1 << 5;
            return mask;
        }

        private bool matches_entry_state (StatusEntry e) {
            if (e.conflict != ConflictKind.NONE) {
                return show_conflicts;
            }
            if (e.worktree_status == FileStatus.UNTRACKED && !e.staged) {
                return show_untracked;
            }
            if (e.worktree_status == FileStatus.ADDED || e.index_status == FileStatus.ADDED) {
                return show_added;
            }
            if (e.worktree_status == FileStatus.DELETED || e.index_status == FileStatus.DELETED) {
                return show_removed;
            }
            return show_modified;
        }

        private static bool matches_path_filter (string path, string needle, GLib.Regex? regex, bool is_regex) {
            if (needle == "") {
                return true;
            }
            if (is_regex) {
                return regex != null && regex.match (path);
            }
            return needle in path.casefold ();
        }

        private void rebuild () {
            var status = session.status;
            // A refresh without changes (the watcher fires often) must not rebuild every row.
            bool same_status = (status == last_status)
                || (status != null && last_status != null && status.equal_to (last_status));
            uint mask = filter_flags_mask ();
            if (has_built && same_status && filter_text == last_filter
                && directory == last_dir && mask == last_filter_mask) {
                return;
            }
            has_built = true;
            last_status = status;
            last_filter = filter_text;
            last_dir = directory;
            last_filter_mask = mask;
            string raw_filter = filter_text.strip ();
            string needle = raw_filter.casefold ();
            GLib.Regex? filter_regex = null;
            bool use_regex = false;
            bool invalid = false;
            if (regex_filter && raw_filter != "") {
                try {
                    filter_regex = new GLib.Regex (raw_filter, GLib.RegexCompileFlags.CASELESS);
                    use_regex = true;
                } catch (GLib.RegexError e) {
                    // Usually a pattern still being typed ("[a-"): match it as plain text until it
                    // compiles, rather than hiding every file.
                    invalid = true;
                }
            }
            if (filter_regex_invalid != invalid) {
                filter_regex_invalid = invalid;
            }
            var keep = selected;
            bool has_keep_keys = selection.size > 0;
            var keep_keys = has_keep_keys ? selection : null;
            var unstaged_entries = new Gee.ArrayList<StatusEntry> ();
            var staged_entries = new Gee.ArrayList<StatusEntry> ();
            int reselect_u_idx = -1;
            int reselect_s_idx = -1;
            int first_match_u_idx = -1;
            int first_match_s_idx = -1;
            var surviving_keys = new Gee.HashSet<string> ();
            uint changed = 0;
            uint staged_n = 0;
            var dirs = new Gee.TreeSet<string> ();
            var seen_dirs = new Gee.HashSet<string> ();
            string? prev_dir = null;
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
                    if (!matches_path_filter (e.path, needle, filter_regex, use_regex)
                        || !matches_entry_state (e)) {
                        continue;
                    }
                    if (dir_prefix != "" && !e.path.has_prefix (dir_prefix)) {
                        continue;
                    }
                    if (in_worktree) {
                        int idx = unstaged_entries.size;
                        unstaged_entries.add (e);
                        if (keep != null && !keep.staged && keep.path == e.path) {
                            reselect_u_idx = idx;
                        }
                        if (has_keep_keys) {
                            string k = "U:" + e.path;
                            if (keep_keys.contains (k)) {
                                surviving_keys.add (k);
                                if (first_match_u_idx < 0) {
                                    first_match_u_idx = idx;
                                }
                            }
                        }
                    }
                    if (in_index) {
                        int idx = staged_entries.size;
                        staged_entries.add (e);
                        if (keep != null && keep.staged && keep.path == e.path) {
                            reselect_s_idx = idx;
                        }
                        if (has_keep_keys) {
                            string k = "S:" + e.path;
                            if (keep_keys.contains (k)) {
                                surviving_keys.add (k);
                                if (first_match_s_idx < 0) {
                                    first_match_s_idx = idx;
                                }
                            }
                        }
                    }
                }
            }
            update_directories (dirs);
            StatusEntry[] u_arr = new StatusEntry[unstaged_entries.size];
            for (int i = 0; i < unstaged_entries.size; i++) {
                u_arr[i] = unstaged_entries.get (i);
            }
            StatusEntry[] s_arr = new StatusEntry[staged_entries.size];
            for (int i = 0; i < staged_entries.size; i++) {
                s_arr[i] = staged_entries.get (i);
            }
            // Bound lists unselect the rows being replaced; that is not the user's selection.
            _replacing_rows = true;
            unstaged.replace ((owned) u_arr);
            staged.replace ((owned) s_arr);
            _replacing_rows = false;
            changed_count = changed;
            staged_count = staged_n;
            unstaged_hidden = 0;
            staged_hidden = 0;
            hidden_text = "";
            summary_text = changed == 0 ? _("No changes")
                : ngettext ("%u changed file", "%u changed files", changed).printf (changed);
            // Select through target_row (): a chunked replace may still be shrinking the old rows
            // or streaming the new ones, and get_item () only serves rows already visible.
            WorkingFileRow? reselect = null;
            if (reselect_u_idx >= 0 && (uint) reselect_u_idx < unstaged.target_count ()) {
                reselect = unstaged.target_row ((uint) reselect_u_idx);
            } else if (reselect_s_idx >= 0 && (uint) reselect_s_idx < staged.target_count ()) {
                reselect = staged.target_row ((uint) reselect_s_idx);
            } else if (first_match_u_idx >= 0 && (uint) first_match_u_idx < unstaged.target_count ()) {
                reselect = unstaged.target_row ((uint) first_match_u_idx);
            } else if (first_match_s_idx >= 0 && (uint) first_match_s_idx < staged.target_count ()) {
                reselect = staged.target_row ((uint) first_match_s_idx);
            } else if (unstaged.target_count () > 0) {
                reselect = unstaged.target_row (0);
            } else if (staged.target_count () > 0) {
                reselect = staged.target_row (0);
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
