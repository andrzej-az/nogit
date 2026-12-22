using NoGit.Core;

namespace NoGit.ViewModels {

    /** One changed file of a commit or working tree/index entry. */
    public class FileRow : GLib.Object {
        public FileChange change { get; construct; }
        public WorkingFileRow? working_row { get; construct; default = null; }
        public uint position { get; set; }

        public string path { owned get { return change.path; } }
        public string row_key { owned get { return working_row != null ? working_row.row_key : path; } }
        public string name { owned get { return GLib.Path.get_basename (change.path); } }
        public bool is_submodule {
            get {
                return (working_row != null && working_row.is_submodule)
                    || change.old_mode == "160000"
                    || change.new_mode == "160000";
            }
        }
        public bool is_out_of_sync {
            get { return working_row != null && working_row.is_out_of_sync; }
        }
        public string relative_dir {
            owned get {
                string dir = GLib.Path.get_dirname (change.path);
                return dir == "." ? "" : dir;
            }
        }
        /** "Modified", "Added", "Deleted", "Renamed", "Copied", "Type changed", "Conflict", "Staged", "Untracked". */
        public string state_text {
            owned get {
                return working_row != null ? working_row.state_text : FilesPanelViewModel.state_label (change.kind);
            }
        }
        /** State name for icons / CSS (see Format.file_state). */
        public string state_key {
            owned get {
                if (working_row != null && working_row.is_untracked) {
                    return "untracked";
                }
                return FilesPanelViewModel.state_key_of (change.kind);
            }
        }

        public FileRow (FileChange change) {
            Object (change: change);
        }

        public FileRow.for_working (FileChange change, WorkingFileRow working_row) {
            Object (change: change, working_row: working_row);
        }
    }

    /**
     * Lazy {@link GLib.ListModel} backing {@link FilesPanelViewModel}: avoids allocating thousands
     * of {@link FileRow} / {@link WorkingFileRow} objects upfront and chunks large replacements
     * across idle frames to stay well under the 50 ms main-loop stall threshold.
     */
    public class FileRowStore : GLib.Object, GLib.ListModel {
        private const uint SYNC_LIMIT = 500;
        private const uint INITIAL_CHUNK = 40;
        private const uint WARM_THRESHOLD = 240;
        private const uint CHUNK_SIZE = 200;
        private const uint SHRINK_TARGET = 200;

        private FileChange?[] commit_items = {};
        private StatusEntry?[] status_items = {};
        private bool[] status_staged = {};
        private FileRow?[] slots = {};
        private uint total_len = 0;
        /** Leading rows of the current list that are not staged (working-tree rows come first). */
        private uint unstaged_len = 0;
        private uint visible_len = 0;
        private uint idle_id = 0;
        private uint generation = 0;

        public GLib.Type get_item_type () {
            return typeof (FileRow);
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
            var row = make_row (commit_items, status_items, status_staged, position);
            slots[position] = row;
            return row;
        }

        /**
         * The row at `position` of the list this store is converging to: the pending list while a
         * chunked replace is still shrinking or streaming, else the current one — even if that
         * row isn't visible yet. The same object is what {@link get_item} returns once the row
         * streams in, so a selection taken right after a replace stays valid (and never points
         * into the old rows).
         */
        public FileRow? target_row (uint position) {
            if (transition_pending) {
                if (position >= pending_total) {
                    return null;
                }
                if (pending_slots[position] == null) {
                    pending_slots[position] = make_row (pending_commit, pending_status, pending_staged, position);
                }
                return pending_slots[position];
            }
            if (position >= total_len) {
                return null;
            }
            if (slots[position] == null) {
                slots[position] = make_row (commit_items, status_items, status_staged, position);
            }
            return slots[position];
        }

        /** The store holds working tree / index rows (not a commit's files). */
        public bool is_working { get { return status_items.length > 0; } }

        /**
         * Rows `[0, split)` are working-tree (unstaged) rows and `[split, n)` staged ones; the
         * list keeps that order. A commit's files are one run: the split is the row count.
         */
        public uint section_split () {
            return uint.min (is_working ? unstaged_len : total_len, visible_len);
        }

        /** Row count of the list this store is converging to (see {@link target_row}). */
        public uint target_count () {
            return transition_pending ? pending_total : total_len;
        }

        private static FileRow make_row (FileChange?[] c_items, StatusEntry?[] s_items, bool[] s_staged, uint position) {
            FileRow row;
            if (s_items.length > 0) {
                var e = s_items[position];
                bool staged = s_staged[position];
                var wr = new WorkingFileRow (e, staged);
                var ch = new FileChange (
                    FilesPanelViewModel.change_kind_for (wr.status),
                    wr.path,
                    wr.old_path,
                    e.similarity > 0 ? e.similarity : 0,
                    0, 0, false, "", "",
                    e.path_bytes,
                    e.orig_path_bytes
                );
                row = new FileRow.for_working (ch, wr);
            } else {
                row = new FileRow (c_items[position]);
            }
            row.position = position;
            return row;
        }

        public bool find (GLib.Object item, out uint position) {
            var row = item as FileRow;
            if (row != null && row.position < visible_len && slots[row.position] == row) {
                position = row.position;
                return true;
            }
            for (uint i = 0; i < visible_len; i++) {
                if (slots[i] == item) {
                    position = i;
                    return true;
                }
            }
            position = uint.MAX;
            return false;
        }

        public void cancel () {
            generation++;
            if (idle_id != 0) {
                GLib.Source.remove (idle_id);
                idle_id = 0;
            }
            transition_pending = false;
            pending_slots = {};
        }

        public void replace_changes (owned FileChange[] next) {
            cancel ();
            uint new_n = next.length;
            uint old_n = visible_len;
            if (old_n <= SYNC_LIMIT && new_n <= SYNC_LIMIT) {
                status_items = {};
                status_staged = {};
                commit_items = (owned) next;
                total_len = new_n;
                visible_len = new_n;
                slots = new FileRow?[new_n];
                if (old_n > 0 || new_n > 0) {
                    items_changed (0, old_n, new_n);
                }
                return;
            }
            FileChange?[] next_nullable = new FileChange?[new_n];
            for (uint i = 0; i < new_n; i++) {
                next_nullable[i] = next[i];
            }
            apply_chunked ((owned) next_nullable, {}, {}, new_n);
        }

        public void replace_working (owned StatusEntry[] next_entries, owned bool[] next_staged) {
            cancel ();
            uint new_n = next_entries.length;
            uint old_n = visible_len;
            if (old_n <= SYNC_LIMIT && new_n <= SYNC_LIMIT) {
                commit_items = {};
                status_items = new StatusEntry?[new_n];
                for (uint i = 0; i < new_n; i++) {
                    status_items[i] = next_entries[i];
                }
                status_staged = (owned) next_staged;
                unstaged_len = count_unstaged (status_staged);
                total_len = new_n;
                visible_len = new_n;
                slots = new FileRow?[new_n];
                if (old_n > 0 || new_n > 0) {
                    items_changed (0, old_n, new_n);
                }
                return;
            }
            StatusEntry?[] next_nullable = new StatusEntry?[new_n];
            for (uint i = 0; i < new_n; i++) {
                next_nullable[i] = next_entries[i];
            }
            apply_chunked ({}, (owned) next_nullable, (owned) next_staged, new_n);
        }

        private static uint count_unstaged (bool[] staged) {
            uint n = 0;
            while (n < staged.length && !staged[n]) {
                n++;
            }
            return n;
        }

        private FileChange?[] pending_commit = {};
        private StatusEntry?[] pending_status = {};
        private bool[] pending_staged = {};
        private uint pending_total = 0;
        private FileRow?[] pending_slots = {};
        private bool transition_pending = false;
        private bool shrinking = false;
        private bool swapped = false;

        private void apply_chunked (
            owned FileChange?[] c_items,
            owned StatusEntry?[] s_items,
            owned bool[] s_staged,
            uint next_total
        ) {
            pending_commit = (owned) c_items;
            pending_status = (owned) s_items;
            pending_staged = (owned) s_staged;
            pending_total = next_total;
            pending_slots = new FileRow?[next_total];
            transition_pending = true;
            shrinking = (visible_len > SHRINK_TARGET);
            swapped = false;
            uint gen = generation;
            if (!step_chunk ()) {
                return;
            }
            idle_id = GLib.Idle.add_full (GLib.Priority.DEFAULT_IDLE + 8, () => {
                if (gen != generation) {
                    return GLib.Source.REMOVE;
                }
                bool more = step_chunk ();
                if (!more) {
                    idle_id = 0;
                    return GLib.Source.REMOVE;
                }
                return GLib.Source.CONTINUE;
            });
        }

        private bool step_chunk () {
            if (shrinking) {
                if (visible_len > SHRINK_TARGET) {
                    uint rem = uint.min (visible_len - SHRINK_TARGET, CHUNK_SIZE);
                    uint pos = visible_len - rem;
                    visible_len = pos;
                    items_changed (pos, rem, 0);
                    return true;
                }
                shrinking = false;
            }
            if (!swapped) {
                swapped = true;
                uint old_n = visible_len;
                commit_items = (owned) pending_commit;
                status_items = (owned) pending_status;
                status_staged = (owned) pending_staged;
                unstaged_len = count_unstaged (status_staged);
                pending_commit = {};
                pending_status = {};
                pending_staged = {};
                total_len = pending_total;
                slots = (owned) pending_slots;   // rows handed out by target_row () stay the same objects
                pending_slots = {};
                transition_pending = false;
                uint first_n = uint.min (total_len, INITIAL_CHUNK);
                visible_len = first_n;
                if (old_n > 0 || first_n > 0) {
                    items_changed (0, old_n, first_n);
                }
                return visible_len < total_len;
            }
            if (visible_len < total_len) {
                uint step = (visible_len < WARM_THRESHOLD) ? INITIAL_CHUNK : CHUNK_SIZE;
                uint add_n = uint.min (total_len - visible_len, step);
                uint pos = visible_len;
                visible_len += add_n;
                items_changed (pos, 0, add_n);
                return visible_len < total_len;
            }
            return false;
        }
    }

    /**
     * Changed files of the selected commit or working tree/index, with a name filter. The first
     * file is selected when the list changes (if the previous selection is gone); the list may
     * select several (see `multi_selected`).
     */
    public class FilesPanelViewModel : ViewModel {
        public const int MAX_LIST_ROWS = 200;

        public FileRowStore files { get; private set; }
        public string filter_text { get; set; default = ""; }
        public bool show_modified { get; set; default = true; }
        public bool show_added { get; set; default = true; }
        public bool show_removed { get; set; default = true; }
        public bool show_untracked { get; set; default = true; }
        /** The focused file: the one the Changes panel and the file tools act on. */
        public FileRow? selected { get; set; }
        /**
         * More than one file is selected in the list (set by the list). The Changes panel then
         * shows nothing; `selected` stays the focused one of them.
         */
        public bool multi_selected { get; set; default = false; }
        /** The files selected in the list while `multi_selected` (set by the list). */
        private Gee.List<FileRow> multi_rows = new Gee.ArrayList<FileRow> ();
        /** Commit the files belong to (null when nothing or working tree is shown). */
        public Oid? commit_oid { get; private set; }
        public bool is_working_tree { get; private set; default = false; }
        public uint total_count { get; private set; default = 0; }
        /** Matching files omitted from `files` by `MAX_LIST_ROWS` (computed after filtering). */
        public uint hidden_count { get; private set; default = 0; }
        public string hidden_text { get; private set; default = ""; }
        /** Selected when the previously selected file is not in the list (scoped log: its file). */
        public string? preferred_path { get; set; default = null; }

        private Gee.List<FileChange> changes = new Gee.ArrayList<FileChange> ();
        private StatusEntry[] working_entries = {};
        private bool[] working_staged = {};

        construct {
            files = new FileRowStore ();
            notify["filter-text"].connect (on_filter_changed);
            notify["show-modified"].connect (on_filter_changed);
            notify["show-added"].connect (on_filter_changed);
            notify["show-removed"].connect (on_filter_changed);
            notify["show-untracked"].connect (on_filter_changed);
        }

        public override void dispose_vm () {
            if (files != null) {
                files.cancel ();
            }
            base.dispose_vm ();
        }

        internal static bool path_matches_scope (string? p, string? scope_path) {
            if (p == null) {
                return false;
            }
            if (scope_path == null || p == scope_path) {
                return true;
            }
            string prefix = scope_path.has_suffix ("/") ? scope_path : scope_path + "/";
            return p.has_prefix (prefix);
        }

        public void show_changes (Oid? commit, Gee.List<FileChange>? list) {
            commit_oid = commit;
            is_working_tree = false;
            working_entries = {};
            working_staged = {};
            changes = list ?? new Gee.ArrayList<FileChange> ();
            total_count = changes.size;
            rebuild ();
        }

        public void show_working_status (StatusSnapshot? status, string? scope_path = null) {
            commit_oid = null;
            is_working_tree = true;
            changes = new Gee.ArrayList<FileChange> ();
            // Working-tree rows first, then the index (as in the Working Tree window's two lists).
            var unstaged_entries = new Gee.ArrayList<StatusEntry> ();
            var staged_entries = new Gee.ArrayList<StatusEntry> ();
            if (status != null) {
                foreach (var e in status.entries) {
                    if (e.worktree_status == FileStatus.IGNORED) {
                        continue;
                    }
                    if (scope_path != null && !path_matches_scope (e.path, scope_path)
                        && !path_matches_scope (e.orig_path, scope_path)) {
                        continue;
                    }
                    if (e.unstaged || e.conflict != ConflictKind.NONE) {
                        unstaged_entries.add (e);
                    }
                    if (e.staged && e.conflict == ConflictKind.NONE) {
                        staged_entries.add (e);
                    }
                }
            }
            int n_unstaged = unstaged_entries.size;
            int n = n_unstaged + staged_entries.size;
            working_entries = new StatusEntry[n];
            working_staged = new bool[n];
            for (int i = 0; i < n; i++) {
                bool staged = i >= n_unstaged;
                working_entries[i] = staged ? staged_entries.get (i - n_unstaged) : unstaged_entries.get (i);
                working_staged[i] = staged;
            }
            total_count = working_entries.length;
            rebuild ();
        }

        /** Records the list's selection; `focus` becomes `selected`. */
        public void set_selection (Gee.List<FileRow> rows, FileRow? focus) {
            multi_rows = new Gee.ArrayList<FileRow> ();
            multi_rows.add_all (rows);
            multi_selected = rows.size > 1;
            if (focus != null && focus != selected) {
                selected = focus;
            }
        }

        /** The selected files: the list's selection, or just the focused file. */
        public Gee.List<FileRow> selected_rows () {
            var rows = new Gee.ArrayList<FileRow> ();
            if (multi_selected) {
                rows.add_all (multi_rows);
            } else if (selected != null) {
                rows.add (selected);
            }
            return rows;
        }

        /**
         * The selected files' names, paths or absolute paths (under `work_tree`), one per line
         * (each file once).
         */
        public string selected_text (SelectedTextKind kind, GLib.File? work_tree = null) {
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
                        line = (work_tree != null ? work_tree.resolve_relative_path (r.path).get_path () : null) ?? r.path;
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

        private void on_filter_changed () {
            rebuild ();
        }

        private void rebuild () {
            string needle = filter_text.strip ().casefold ();
            string? keep = selected != null ? selected.row_key : null;
            int reselect_idx = -1;
            int preferred_idx = -1;
            if (is_working_tree) {
                var filt_e = new Gee.ArrayList<StatusEntry> ();
                var filt_s = new Gee.ArrayList<bool> ();
                for (int i = 0; i < working_entries.length; i++) {
                    var e = working_entries[i];
                    if ((needle != "" && !(needle in e.path.casefold ()))
                        || !matches_working_filter (e)) {
                        continue;
                    }
                    bool s = working_staged[i];
                    int pos = filt_e.size;
                    if (keep != null && ((s ? "S:" : "U:") + e.path) == keep) {
                        reselect_idx = pos;
                    }
                    if (preferred_idx < 0 && preferred_path != null
                        && (e.path == preferred_path || e.orig_path == preferred_path)) {
                        preferred_idx = pos;
                    }
                    filt_e.add (e);
                    filt_s.add (s);
                }
                StatusEntry[] out_e = new StatusEntry[filt_e.size];
                bool[] out_s = new bool[filt_e.size];
                for (int i = 0; i < filt_e.size; i++) {
                    out_e[i] = filt_e.get (i);
                    out_s[i] = filt_s.get (i);
                }
                files.replace_working ((owned) out_e, (owned) out_s);
            } else {
                var filt_c = new Gee.ArrayList<FileChange> ();
                foreach (var ch in changes) {
                    if ((needle != "" && !(needle in ch.path.casefold ()))
                        || !matches_change_filter (ch.kind)) {
                        continue;
                    }
                    int pos = filt_c.size;
                    if (keep != null && ch.path == keep) {
                        reselect_idx = pos;
                    }
                    if (preferred_idx < 0 && preferred_path != null
                        && (ch.path == preferred_path || ch.old_path == preferred_path)) {
                        preferred_idx = pos;
                    }
                    filt_c.add (ch);
                }
                FileChange[] out_c = new FileChange[filt_c.size];
                for (int i = 0; i < filt_c.size; i++) {
                    out_c[i] = filt_c.get (i);
                }
                files.replace_changes ((owned) out_c);
            }
            hidden_count = 0;
            hidden_text = "";
            // Select through target_row (): a chunked replace may still be shrinking the old rows
            // or streaming the new ones, and get_item () only serves rows already visible.
            // The rows were replaced, so the list's selection is gone: back to one focused file.
            multi_selected = false;
            multi_rows = new Gee.ArrayList<FileRow> ();
            int sel_idx = reselect_idx >= 0 ? reselect_idx : (preferred_idx >= 0 ? preferred_idx : 0);
            if (sel_idx >= 0 && (uint) sel_idx < files.target_count ()) {
                selected = files.target_row ((uint) sel_idx);
            } else if (files.target_count () > 0) {
                selected = files.target_row (0);
            } else {
                selected = null;
            }
        }

        private bool matches_working_filter (StatusEntry e) {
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

        private bool matches_change_filter (ChangeKind kind) {
            switch (kind) {
                case ChangeKind.ADDED:
                    return show_added;
                case ChangeKind.DELETED:
                    return show_removed;
                default:
                    return show_modified;
            }
        }

        internal static ChangeKind change_kind_for (FileStatus s) {
            switch (s) {
                case FileStatus.ADDED:
                case FileStatus.UNTRACKED:
                    return ChangeKind.ADDED;
                case FileStatus.DELETED:
                    return ChangeKind.DELETED;
                case FileStatus.RENAMED:
                    return ChangeKind.RENAMED;
                case FileStatus.COPIED:
                    return ChangeKind.COPIED;
                case FileStatus.TYPE_CHANGED:
                    return ChangeKind.TYPE_CHANGED;
                case FileStatus.UNMERGED:
                    return ChangeKind.UNMERGED;
                default:
                    return ChangeKind.MODIFIED;
            }
        }

        public static string state_label (ChangeKind kind) {
            switch (kind) {
                case ChangeKind.ADDED: return _("Added");
                case ChangeKind.DELETED: return _("Deleted");
                case ChangeKind.RENAMED: return _("Renamed");
                case ChangeKind.COPIED: return _("Copied");
                case ChangeKind.TYPE_CHANGED: return _("Type changed");
                case ChangeKind.UNMERGED: return _("Conflict");
                default: return _("Modified");
            }
        }

        public static string state_key_of (ChangeKind kind) {
            switch (kind) {
                case ChangeKind.ADDED: return "added";
                case ChangeKind.COPIED: return "added";
                case ChangeKind.DELETED: return "removed";
                case ChangeKind.RENAMED: return "renamed";
                case ChangeKind.UNMERGED: return "conflict";
                default: return "modified";
            }
        }
    }
}
