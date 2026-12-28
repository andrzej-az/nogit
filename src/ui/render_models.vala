namespace NoGit.UI {

    /**
     * One line of a side-by-side diff view, ready for {@link Widgets.populate_diff_side}.
     */
    public class DiffTextLine : GLib.Object {
        public int line_no { get; private set; }
        public string kind { get; private set; }
        public string text { get; private set; }

        public DiffTextLine (int line_no, string kind, string text) {
            this.line_no = line_no;
            this.kind = kind;
            this.text = text;
        }
    }

    /**
     * A ref pill drawn on a commit or journal graph row.
     */
    public class RefPillSpec : GLib.Object {
        public string label { get; private set; }
        public string kind { get; private set; }
        /** A worktree's palette color (a folder mark, or a dot on HEAD), or "". */
        public string color { get; private set; }

        public RefPillSpec (string label, string kind, string color = "") {
            this.label = label;
            this.kind = kind;
            this.color = color;
        }
    }

    /**
     * A ribbon band between two diff/conflict panes or a marker tick on the overview stripe.
     */
    public class RibbonSpec : GLib.Object {
        public double left_start { get; private set; }
        public double left_end { get; private set; }
        public double right_start { get; private set; }
        public double right_end { get; private set; }
        public string kind { get; private set; }
        public string? glyph { get; private set; }
        public double y { get; private set; }
        public double h { get; private set; }
        /** Conflict region the band belongs to (-1: none). */
        public int region_index { get; set; default = -1; }
        /**
         * Clickable marker drawn on the band in place of the glyph (Conflict Solver): "take_right"
         * (»), "take_left" («), "append" (+) or "delete" (×); null for none.
         */
        public string? badge { get; set; default = null; }
        /** The marker sits on the ribbon edge next to the left pane (else the right one). */
        public bool badge_at_left { get; set; default = false; }

        public RibbonSpec.diff (
            double left_start,
            double left_end,
            double right_start,
            double right_end,
            string kind,
            string? glyph = null
        ) {
            this.left_start = left_start;
            this.left_end = left_end;
            this.right_start = right_start;
            this.right_end = right_end;
            this.kind = kind;
            this.glyph = glyph;
            this.y = left_start;
            this.h = left_end - left_start;
        }

        public RibbonSpec.marker (double y, double h, string kind) {
            this.y = y;
            this.h = h;
            this.left_start = y;
            this.left_end = y + h;
            this.right_start = y;
            this.right_end = y + h;
            this.kind = kind;
            this.glyph = null;
        }
    }

    /**
     * Row model for {@link Renderers.draw_commit_graph}.
     */
    public class CommitGraphRow : GLib.Object {
        public string sha { get; private set; }
        public Gee.ArrayList<string> parents { get; private set; }
        public int lane { get; private set; }
        public bool is_head { get; private set; }
        public bool selected { get; private set; }
        public Gee.ArrayList<RefPillSpec> refs { get; private set; }
        public string? ci_status { get; private set; }
        public string initials { get; private set; }
        public string timestamp { get; private set; }
        public string subject { get; private set; }

        public CommitGraphRow (
            string sha,
            string[] parents,
            int lane,
            bool is_head,
            bool selected,
            RefPillSpec[] refs,
            string? ci_status,
            string initials,
            string timestamp,
            string subject
        ) {
            this.sha = sha;
            this.parents = new Gee.ArrayList<string> ();
            foreach (string p in parents) {
                this.parents.add (p);
            }
            this.lane = lane;
            this.is_head = is_head;
            this.selected = selected;
            this.refs = new Gee.ArrayList<RefPillSpec> ();
            foreach (var r in refs) {
                this.refs.add (r);
            }
            this.ci_status = ci_status;
            this.initials = initials;
            this.timestamp = timestamp;
            this.subject = subject;
        }
    }

    /**
     * Row model for {@link Renderers.draw_journal_graph}.
     */
    public class JournalGraphRow : GLib.Object {
        public string state { get; private set; }
        public bool is_head { get; private set; }
        public bool selected { get; private set; }
        public Gee.ArrayList<RefPillSpec> refs { get; private set; }
        public string initials { get; private set; }
        public string timestamp { get; private set; }
        public string subject { get; private set; }

        public JournalGraphRow (
            string state,
            bool is_head,
            string initials,
            string timestamp,
            string subject,
            RefPillSpec[] refs,
            bool selected = false
        ) {
            this.state = state;
            this.is_head = is_head;
            this.initials = initials;
            this.timestamp = timestamp;
            this.subject = subject;
            this.refs = new Gee.ArrayList<RefPillSpec> ();
            foreach (var r in refs) {
                this.refs.add (r);
            }
            this.selected = selected;
        }
    }
}
