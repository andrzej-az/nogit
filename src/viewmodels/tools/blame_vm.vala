using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum BlameHighlight { AGE, AUTHOR }

    /** One line of a blamed file. */
    public class BlameLineRow : GLib.Object {
        public int line_no { get; construct; }
        public string text { get; construct; }
        public BlameCommit commit { get; construct; }
        /** Line number and path in `commit`'s version of the file. */
        public int orig_line { get; construct; }
        public string orig_path { get; construct; }
        /** 0 = newest line of the file, 1 = oldest. */
        public double age { get; set; }
        /** Index of the author among the file's authors (newest first), for author colours. */
        public int author_index { get; set; }

        public bool uncommitted { get { return commit.oid.hex.has_prefix ("0000000000"); } }
        public string short_id { owned get { return uncommitted ? "" : commit.oid.short_hex (); } }
        public string author { owned get { return uncommitted ? _("Not committed") : commit.author.name; } }
        public string date_text { owned get { return Format.relative_date (commit.author.when); } }
        /** "M" not committed yet, "^" boundary commit, else "". */
        public string status { owned get { return uncommitted ? "M" : (commit.boundary ? "^" : ""); } }

        public BlameLineRow (int line_no, string text, BlameCommit commit, int orig_line, string orig_path) {
            Object (line_no: line_no, text: text, commit: commit, orig_line: orig_line, orig_path: orig_path);
        }
    }

    /** One revision in the history of a line: the commit that last changed it, then earlier ones. */
    public class LineRevision : GLib.Object {
        public BlameCommit commit { get; construct; }
        public string text { get; construct; }
        public string path { get; construct; }

        public bool uncommitted { get { return commit.oid.hex.has_prefix ("0000000000"); } }
        public string short_id { owned get { return uncommitted ? _("Working Tree") : commit.oid.short_hex (); } }
        public string date_text { owned get { return Format.relative_date (commit.author.when); } }
        public string author { owned get { return uncommitted ? _("Not committed") : commit.author.name; } }
        public string summary { owned get { return uncommitted ? "" : commit.summary; } }

        public LineRevision (BlameCommit commit, string text, string path) {
            Object (commit: commit, text: text, path: path);
        }
    }

    /**
     * Blame window (read side): the file annotated line by line, highlight by age or author,
     * previous / next change (hunk), "blame parent" of the selected line's commit, and the
     * history of the selected line. The history follows each commit's "previous" revision at the
     * same line number (git blame's own "prior revision" step), so it is a close approximation
     * where a commit moved lines around.
     */
    public class BlameViewModel : RepositoryViewModel {
        public const int MAX_HISTORY = 20;

        public FileTarget? target { get; construct; }
        public GLib.ListStore lines { get; private set; }
        public GLib.ListStore line_history { get; private set; }
        public BlameHighlight highlight { get; set; default = BlameHighlight.AGE; }
        /** 1-based selected line (0 = none). */
        public int selected_line { get; set; default = 0; }
        /** Path and revision being blamed (change with blame_parent). Null revision = working tree. */
        public string path { get; private set; default = ""; }
        public string? revision { get; private set; default = null; }
        public string window_title { get; private set; default = ""; }
        /** "4e1167f1" or "Working Tree". */
        public string revision_label { get; private set; default = ""; }
        /** "16 lines · 6 authors". */
        public string summary_text { get; private set; default = ""; }
        /** "Line 4 · Stuart Corrans (Today 14:22)". */
        public string current_line_text { get; private set; default = ""; }
        /** "3 revisions across 21d", "1 revision". */
        public string history_summary { get; private set; default = ""; }
        /** "Line 4 of 16 · Commit 4e1167f1 · Highlight: Age". */
        public string status_text { get; private set; default = ""; }
        /** Short id of the selected line's commit ("" when not committed). */
        public string selected_commit_id { get; private set; default = ""; }
        public bool loading { get; private set; default = false; }
        public uint64 soft_limit_bytes { get; set; default = LargeFileGuard.DEFAULT_SOFT_LIMIT_BYTES; }
        public bool large_file_blocked { get; private set; default = false; }
        public bool large_file_over_limit { get; private set; default = false; }
        public bool large_file_can_show_anyway { get; private set; default = false; }
        public bool large_file_can_open_compare { get; private set; default = false; }
        public string? large_file_notice { get; private set; default = null; }

        private bool allow_large_for_current = false;
        private GLib.Cancellable? load_cancel = null;
        private GLib.Cancellable? history_cancel = null;

        public BlameViewModel (RepositorySession session, FileTarget? target) {
            Object (session: session, target: target);
        }

        construct {
            window_title = _("Blame");
            lines = new GLib.ListStore (typeof (BlameLineRow));
            line_history = new GLib.ListStore (typeof (LineRevision));
            if (target != null) {
                path = target.path;
                revision = target.commit != null ? target.commit.hex : null;
            }
            notify["selected-line"].connect (on_selection_changed);
            notify["highlight"].connect (update_status);
            reload.begin ();
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            if (history_cancel != null) {
                history_cancel.cancel ();
            }
            base.dispose_vm ();
        }

        public BlameLineRow? selected_row () {
            if (selected_line < 1 || selected_line > (int) lines.get_n_items ()) {
                return null;
            }
            return (BlameLineRow) lines.get_item (selected_line - 1);
        }

        /** First line of the next block of lines from one commit. */
        public void next_change () {
            var row = selected_row ();
            int n = (int) lines.get_n_items ();
            for (int i = selected_line; row != null && i < n; i++) {
                var other = (BlameLineRow) lines.get_item (i);
                if (!Oid.equal (other.commit.oid, row.commit.oid)) {
                    selected_line = i + 1;
                    return;
                }
            }
        }

        /** First line of the previous block of lines from one commit. */
        public void prev_change () {
            var row = selected_row ();
            if (row == null) {
                return;
            }
            int i = selected_line - 2;
            // Skip the rest of the current block, then find the start of the block before it.
            while (i >= 0 && Oid.equal (((BlameLineRow) lines.get_item (i)).commit.oid, row.commit.oid)) {
                i--;
            }
            if (i < 0) {
                return;
            }
            var prev = ((BlameLineRow) lines.get_item (i)).commit.oid;
            while (i > 0 && Oid.equal (((BlameLineRow) lines.get_item (i - 1)).commit.oid, prev)) {
                i--;
            }
            selected_line = i + 1;
        }

        /** Blames the version before the selected line's commit, keeping (about) the same line. */
        public bool blame_parent () {
            var row = selected_row ();
            if (row == null || row.uncommitted || row.commit.previous_oid == null) {
                return false;
            }
            path = row.commit.previous_path ?? row.orig_path;
            revision = row.commit.previous_oid.hex;
            allow_large_for_current = false;
            int keep = row.orig_line;
            reload.begin ((o, r) => {
                reload.end (r);
                selected_line = int.min (keep, (int) lines.get_n_items ());
            });
            return true;
        }

        public void show_anyway () {
            if (large_file_over_limit) {
                return;
            }
            allow_large_for_current = true;
            reload.begin ();
        }

        public void cancel_load () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            loading = false;
            large_file_blocked = true;
            large_file_can_show_anyway = !large_file_over_limit;
            large_file_notice = _("Cancelled loading large blame.");
            status_text = large_file_notice;
        }

        protected override void on_head_changed () {
            if (revision == null) {
                reload.begin ();
            }
        }

        protected override void on_status_changed () {
            if (revision == null) {
                reload.begin ();
            }
        }

        public async void reload () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            large_file_blocked = false;
            large_file_over_limit = false;
            large_file_can_show_anyway = false;
            large_file_can_open_compare = false;
            large_file_notice = null;
            window_title = target != null ? _("Blame — %s").printf (GLib.Path.get_basename (path)) : _("Blame");
            revision_label = revision != null ? revision.substring (0, int.min (8, revision.length)) : _("Working Tree");
            if (target == null) {
                lines.remove_all ();
                summary_text = "";
                status_text = _("No file selected");
                return;
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            loading = true;
            try {
                BlobSpec bspec = (revision != null && revision != "")
                    ? new BlobSpec (BlobKind.REVISION, path, revision)
                    : new BlobSpec (BlobKind.WORKTREE, path);
                int64 sz = yield session.backend.object_size (session.info, bspec, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                if (sz > 0) {
                    var dec = LargeFileGuard.evaluate_file (
                        (uint64) sz, soft_limit_bytes, false, allow_large_for_current, "file", true
                    );
                    if (dec.blocked) {
                        lines.remove_all ();
                        line_history.remove_all ();
                        large_file_blocked = true;
                        large_file_over_limit = dec.over_hard_limit;
                        large_file_can_show_anyway = dec.can_show_anyway;
                        large_file_can_open_compare = dec.can_open_in_compare;
                        large_file_notice = dec.notice_text;
                        summary_text = dec.notice_text ?? "";
                        status_text = dec.notice_text ?? "";
                        loading = false;
                        return;
                    }
                }
                var q = new BlameQuery (path);
                q.revision = revision;
                var result = yield session.backend.blame (session.info, q, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                apply (result);
                error_message = null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    error_message = e.message;
                    lines.remove_all ();
                    summary_text = "";
                    status_text = e.message;
                }
            }
            if (!cancel.is_cancelled ()) {
                loading = false;
            }
        }

        private void apply (BlameResult result) {
            int keep = selected_line;
            var items = new GLib.Object[result.lines.size];
            int64 newest = int64.MIN;
            int64 oldest = int64.MAX;
            var author_order = new Gee.ArrayList<string> ();
            var author_newest = new Gee.HashMap<string, int64?> ();
            foreach (var h in result.hunks) {
                for (int k = 0; k < h.line_count; k++) {
                    int line = h.final_line + k;
                    if (line < 1 || line > result.lines.size) {
                        continue;
                    }
                    var row = new BlameLineRow (line, result.lines.get (line - 1), h.commit, h.orig_line + k, h.orig_path);
                    items[line - 1] = row;
                    if (!row.uncommitted) {
                        int64 t = h.commit.author.when.to_unix ();
                        newest = int64.max (newest, t);
                        oldest = int64.min (oldest, t);
                        string name = h.commit.author.name;
                        if (!author_newest.has_key (name) || author_newest.get (name) < t) {
                            author_newest.set (name, t);
                        }
                    }
                }
            }
            foreach (var name in author_newest.keys) {
                author_order.add (name);
            }
            author_order.sort ((a, b) => {
                int64 ta = author_newest.get (a);
                int64 tb = author_newest.get (b);
                return ta > tb ? -1 : (ta < tb ? 1 : strcmp (a, b));
            });
            var filled = new Gee.ArrayList<GLib.Object> ();
            foreach (var obj in items) {
                var row = obj as BlameLineRow;
                if (row == null) {
                    continue;   // a line no hunk covers (should not happen)
                }
                if (row.uncommitted || newest == oldest) {
                    row.age = 0.0;
                } else {
                    row.age = (double) (newest - row.commit.author.when.to_unix ()) / (double) (newest - oldest);
                }
                row.author_index = row.uncommitted ? -1 : author_order.index_of (row.commit.author.name);
                filled.add (row);
            }
            lines.splice (0, lines.get_n_items (), filled.to_array ());
            summary_text = "%d %s · %d %s".printf (filled.size, filled.size == 1 ? "line" : "lines",
                                                  author_order.size, author_order.size == 1 ? "author" : "authors");
            int sel = keep > 0 ? int.min (keep, filled.size) : (filled.size > 0 ? 1 : 0);
            if (sel == selected_line) {
                on_selection_changed ();
            } else {
                selected_line = sel;
            }
        }

        private void on_selection_changed () {
            var row = selected_row ();
            selected_commit_id = row != null ? row.short_id : "";
            current_line_text = row != null
                ? "Line %d · %s (%s)".printf (row.line_no, row.author, row.date_text) : "";
            update_status ();
            load_history.begin (row);
        }

        private void update_status () {
            var row = selected_row ();
            string mode = highlight == BlameHighlight.AGE ? _("Age") : _("Author");
            if (row == null) {
                status_text = _("Highlight: %s").printf (mode);
                return;
            }
            status_text = _("Line %d of %u · %s · Highlight: %s").printf (
                row.line_no, lines.get_n_items (),
                row.uncommitted ? _("Not committed") : _("Commit %s").printf (row.short_id), mode);
        }

        private async void load_history (BlameLineRow? row) {
            if (history_cancel != null) {
                history_cancel.cancel ();
            }
            line_history.remove_all ();
            history_summary = "";
            if (row == null) {
                return;
            }
            var cancel = new GLib.Cancellable ();
            history_cancel = cancel;
            var revisions = new Gee.ArrayList<LineRevision> ();
            var seen = new Gee.HashSet<string> ();
            BlameCommit commit = row.commit;
            string text = row.text;
            string at_path = row.orig_path;
            int at_line = row.orig_line;
            try {
                while (revisions.size < MAX_HISTORY && seen.add (commit.oid.hex)) {
                    revisions.add (new LineRevision (commit, text, at_path));
                    if (commit.boundary || commit.previous_oid == null) {
                        break;
                    }
                    var q = new BlameQuery (commit.previous_path ?? at_path);
                    q.revision = commit.previous_oid.hex;
                    q.start_line = at_line;
                    q.end_line = at_line;
                    var result = yield session.backend.blame (session.info, q, cancel);
                    BlameHunk? hit = null;
                    foreach (var h in result.hunks) {
                        if (at_line >= h.final_line && at_line < h.final_line + h.line_count) {
                            hit = h;
                        }
                    }
                    if (hit == null) {
                        break;   // the line did not exist at that position before
                    }
                    at_path = hit.orig_path;
                    text = result.lines.size == 1 ? result.lines.get (0)
                        : (at_line <= result.lines.size ? result.lines.get (at_line - 1) : "");
                    at_line = hit.orig_line + (at_line - hit.final_line);
                    commit = hit.commit;
                }
            } catch (GLib.Error e) {
                if (cancel.is_cancelled ()) {
                    return;
                }
                // A failed step ends the history; what was found so far is still shown.
            }
            if (cancel.is_cancelled ()) {
                return;
            }
            line_history.splice (0, 0, (GLib.Object[]) revisions.to_array ());
            int n = revisions.size;
            if (n == 1) {
                history_summary = _("1 revision");
            } else if (n > 1) {
                string span = Format.relative_date (revisions.get (n - 1).commit.author.when);
                history_summary = _("%d revisions since %s").printf (n, span);
            }
        }
    }
}
