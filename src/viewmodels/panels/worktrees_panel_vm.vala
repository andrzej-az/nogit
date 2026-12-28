using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One small label on a worktree row. Kinds: current, agent, locked, missing, dirty, ahead, behind. */
    public class WorktreeBadge : GLib.Object {
        public string kind { get; construct; }
        public string text { get; construct; }

        public WorktreeBadge (string kind, string text) {
            Object (kind: kind, text: text);
        }
    }

    /**
     * One worktree as the switcher and the Worktrees panel show it: a {@link WorktreeSummary}
     * plus its badges and which actions apply. Badges follow the summary's counts
     * ({@link refresh}); everything else is fixed for the row's life.
     */
    public class WorktreeRow : GLib.Object {
        public WorktreeSummary summary { get; construct; }
        /** The main worktree can take this window when the current worktree goes away. */
        public bool main_available { get; construct; }

        public string color { owned get { return summary.color; } }
        /** The folder name, e.g. "smartgit-login". */
        public string folder { owned get { return summary.display_name; } }
        /** The branch, or the short commit id when detached. */
        public string branch_label { owned get { return summary.branch_label; } }
        public string path { owned get { return summary.path; } }
        public bool is_current { get { return summary.is_current; } }
        public bool is_main { get { return summary.is_main; } }
        public bool is_agent { get { return summary.is_agent; } }
        public bool is_missing { get { return summary.is_missing; } }
        public bool is_locked { get { return summary.is_locked; } }
        public bool is_detached { get { return summary.info.branch == null || summary.info.branch == ""; } }

        public Gee.List<WorktreeBadge> badges { get; private set; }
        /** The badge texts joined with spaces (accessible name, tests). */
        public string badge_text { get; private set; default = ""; }

        /** Opens in this window or a new one: not the current one, and the folder is there. */
        public bool can_switch { get { return !is_current && !is_missing && !summary.info.is_bare; } }
        /** Not the main worktree, not locked, and not the current one unless the window can move to main. */
        public bool can_remove { get { return !is_main && !is_locked && (!is_current || main_available); } }
        public bool can_lock { get { return !is_main && !is_locked; } }
        public bool can_unlock { get { return is_locked; } }
        /** git refuses to move locked or main worktrees; agents and the open one keep their folder. */
        public bool can_move { get { return !is_main && !is_locked && !is_missing && !is_current && !is_agent; } }

        public WorktreeRow (WorktreeSummary summary, bool main_available) {
            Object (summary: summary, main_available: main_available);
        }

        construct {
            badges = new Gee.ArrayList<WorktreeBadge> ();
            refresh ();
        }

        /** Re-reads the counts; true when a badge changed. */
        public bool refresh () {
            var list = new Gee.ArrayList<WorktreeBadge> ();
            if (is_current) {
                /* TRANSLATORS: badge on the worktree this window shows. */
                list.add (new WorktreeBadge ("current", _("current")));
            }
            if (is_agent) {
                /* TRANSLATORS: badge on a worktree made for an AI agent session. */
                list.add (new WorktreeBadge ("agent", _("AGENT")));
            }
            if (is_locked) {
                /* TRANSLATORS: badge on a worktree locked with `git worktree lock`. */
                list.add (new WorktreeBadge ("locked", _("locked")));
            }
            if (is_missing) {
                /* TRANSLATORS: badge on a worktree whose folder no longer exists. */
                list.add (new WorktreeBadge ("missing", _("missing")));
            }
            if (summary.dirty_count > 0) {
                list.add (new WorktreeBadge ("dirty", "%d ✎".printf (summary.dirty_count)));
            }
            if (summary.ahead > 0) {
                list.add (new WorktreeBadge ("ahead", "↑%d".printf (summary.ahead)));
            }
            if (summary.behind > 0) {
                list.add (new WorktreeBadge ("behind", "↓%d".printf (summary.behind)));
            }
            var sb = new GLib.StringBuilder ();
            foreach (var b in list) {
                if (sb.len > 0) {
                    sb.append_c (' ');
                }
                sb.append (b.text);
            }
            if (sb.str == badge_text && list.size == badges.size) {
                return false;
            }
            badges = list;
            badge_text = sb.str;
            return true;
        }

        /** `needle` must be casefolded; matches folder, branch and path. */
        public bool matches (string needle) {
            if (needle == "") {
                return true;
            }
            return folder.casefold ().contains (needle)
                || branch_label.casefold ().contains (needle)
                || path.casefold ().contains (needle);
        }
    }

    /** Ordering and filtering shared by the switcher and the Worktrees panel. */
    public class WorktreeListing : GLib.Object {
        /** Current first, then main, then by folder name; missing ones last. */
        public static int compare (WorktreeSummary a, WorktreeSummary b) {
            int ra = rank (a);
            int rb = rank (b);
            if (ra != rb) {
                return ra - rb;
            }
            int c = GLib.strcmp (a.display_name.casefold (), b.display_name.casefold ());
            return c != 0 ? c : GLib.strcmp (a.path, b.path);
        }

        private static int rank (WorktreeSummary s) {
            if (s.is_current) {
                return 0;
            }
            if (s.is_missing) {
                return 3;
            }
            return s.is_main ? 1 : 2;
        }

        /** The rows for `summaries` (WorktreeSummary items) matching `filter`, in display order. */
        public static Gee.List<WorktreeRow> rows_for (GLib.ListModel summaries, string filter) {
            var all = new Gee.ArrayList<WorktreeSummary> ();
            bool main_available = false;
            for (uint i = 0; i < summaries.get_n_items (); i++) {
                var s = (WorktreeSummary) summaries.get_item (i);
                all.add (s);
                if (s.is_main && !s.is_missing && !s.info.is_bare) {
                    main_available = true;
                }
            }
            all.sort (compare);
            string needle = filter.strip ().casefold ();
            var rows = new Gee.ArrayList<WorktreeRow> ();
            foreach (var s in all) {
                var row = new WorktreeRow (s, main_available);
                if (row.matches (needle)) {
                    rows.add (row);
                }
            }
            return rows;
        }

        public static int stale_count (GLib.ListModel summaries) {
            int n = 0;
            for (uint i = 0; i < summaries.get_n_items (); i++) {
                if (((WorktreeSummary) summaries.get_item (i)).is_missing) {
                    n++;
                }
            }
            return n;
        }
    }

    /**
     * A filtered, ordered list of the repository's worktrees that follows `session.worktrees`.
     * Rows are rebuilt when the list itself changes; a change of counts only refreshes badges.
     */
    public abstract class WorktreeListViewModel : RepositoryViewModel {
        /** WorktreeRow items. */
        public GLib.ListStore rows { get; private set; }
        public string filter { get; set; default = ""; }
        /** Worktrees whose folder is gone (Prune). */
        public int stale_count { get; private set; default = 0; }
        /** All worktrees, ignoring the filter. */
        public int total_count { get; private set; default = 0; }

        /** A row's badges changed without the list changing. */
        public signal void badges_changed ();

        private bool listening = false;
        private Gee.ArrayList<WorktreeSummary> built_from = new Gee.ArrayList<WorktreeSummary> ();

        construct {
            rows = new GLib.ListStore (typeof (WorktreeRow));
            session.worktrees.changed.connect (on_worktrees_changed);
            notify["filter"].connect (on_filter_changed);
            listening = true;
            session.worktrees.start ();
            rebuild_rows ();
        }

        public override void dispose_vm () {
            if (listening) {
                session.worktrees.changed.disconnect (on_worktrees_changed);
                notify["filter"].disconnect (on_filter_changed);
                listening = false;
            }
            base.dispose_vm ();
        }

        private void on_filter_changed () {
            rebuild_rows ();
        }

        private void on_worktrees_changed () {
            if (same_summaries ()) {
                bool any = false;
                for (uint i = 0; i < rows.get_n_items (); i++) {
                    any = ((WorktreeRow) rows.get_item (i)).refresh () || any;
                }
                if (any) {
                    badges_changed ();
                }
                return;
            }
            rebuild_rows ();
        }

        /* The service still holds the summary objects of the last rebuild. */
        private bool same_summaries () {
            var summaries = session.worktrees.summaries;
            if (summaries.get_n_items () != (uint) built_from.size) {
                return false;
            }
            for (uint i = 0; i < summaries.get_n_items (); i++) {
                if (summaries.get_item (i) != built_from.get ((int) i)) {
                    return false;
                }
            }
            return true;
        }

        protected void rebuild_rows () {
            var summaries = session.worktrees.summaries;
            var list = WorktreeListing.rows_for (summaries, filter);
            total_count = (int) summaries.get_n_items ();
            built_from.clear ();
            for (uint i = 0; i < summaries.get_n_items (); i++) {
                built_from.add ((WorktreeSummary) summaries.get_item (i));
            }
            stale_count = WorktreeListing.stale_count (summaries);
            rows.splice (0, rows.get_n_items (), list.to_array ());
            rows_rebuilt ();
        }

        /** Called after `rows` was replaced. */
        protected virtual void rows_rebuilt () {}

        public WorktreeRow? row_for_path (string path) {
            for (uint i = 0; i < rows.get_n_items (); i++) {
                var r = (WorktreeRow) rows.get_item (i);
                if (r.path == path) {
                    return r;
                }
            }
            return null;
        }
    }

    /**
     * The Worktrees panel (D5): the switcher's rows plus a selection kept across reloads, and
     * the lock, unlock, move and prune commands.
     */
    public class WorktreesPanelViewModel : WorktreeListViewModel {
        public WorktreeRow? selected { get; set; default = null; }

        public WorktreesPanelViewModel (RepositorySession session) {
            Object (session: session);
        }

        protected override void rows_rebuilt () {
            string? keep = selected != null ? selected.path : null;
            selected = keep != null ? row_for_path (keep) : null;
        }

        public async OpOutcome? lock_worktree (WorktreeRow row, string? reason = null) {
            if (!row.can_lock || session.operations == null) {
                return null;
            }
            string? why = (reason != null && reason.strip () != "") ? reason.strip () : null;
            return yield after (yield session.operations.worktree_lock (row.path, why));
        }

        public async OpOutcome? unlock_worktree (WorktreeRow row) {
            if (!row.can_unlock || session.operations == null) {
                return null;
            }
            return yield after (yield session.operations.worktree_unlock (row.path));
        }

        public async OpOutcome? move_worktree (WorktreeRow row, string new_path) {
            if (!row.can_move || session.operations == null || new_path.strip () == "") {
                return null;
            }
            return yield after (yield session.operations.worktree_move (row.path, new_path.strip ()));
        }

        public async OpOutcome? prune () {
            if (session.operations == null) {
                return null;
            }
            return yield after (yield session.operations.worktree_prune ());
        }

        private async OpOutcome after (OpOutcome outcome) {
            yield session.worktrees.refresh ();
            return outcome;
        }
    }
}
