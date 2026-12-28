using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * One worktree row: color dot; folder (bold for this window's) and branch; below them the
     * path in the code font (middle-ellipsized, full path in the tooltip) and the badges. Shared by the Worktrees
     * panel and the worktree switcher so both read as one thing.
     */
    public class WorktreeRowWidget : Gtk.Box {
        private Gtk.Box dot;
        private Gtk.Label folder_lbl;
        private Gtk.Label branch_lbl;
        private Gtk.Label path_lbl;
        private Gtk.Box badge_box;
        private WorktreeRow? row = null;
        private ulong badge_sig = 0;
        private string dot_class = "";

        construct {
            orientation = Gtk.Orientation.HORIZONTAL;
            spacing = 8;
            add_css_class ("sg-wt-row");

            dot = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            dot.add_css_class ("sg-wt-dot");
            dot.valign = Gtk.Align.CENTER;
            dot.halign = Gtk.Align.CENTER;
            append (dot);

            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            text.hexpand = true;
            var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            folder_lbl = new Gtk.Label ("");
            folder_lbl.xalign = 0;
            folder_lbl.ellipsize = Pango.EllipsizeMode.END;
            folder_lbl.add_css_class ("sg-wt-folder");
            branch_lbl = new Gtk.Label ("");
            branch_lbl.xalign = 0;
            branch_lbl.hexpand = true;
            branch_lbl.ellipsize = Pango.EllipsizeMode.END;
            branch_lbl.add_css_class ("sg-muted");
            top.append (folder_lbl);
            top.append (branch_lbl);
            // Second line: the path gives way to the badges (its tooltip has it whole).
            var bottom = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            path_lbl = new Gtk.Label ("");
            path_lbl.xalign = 0;
            path_lbl.hexpand = true;
            path_lbl.ellipsize = Pango.EllipsizeMode.MIDDLE;
            path_lbl.add_css_class ("sg-mono");
            path_lbl.add_css_class ("sg-muted");
            path_lbl.add_css_class ("caption");
            badge_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            badge_box.valign = Gtk.Align.CENTER;
            bottom.append (path_lbl);
            bottom.append (badge_box);
            text.append (top);
            text.append (bottom);
            append (text);
        }

        public void bind (WorktreeRow r) {
            unbind ();
            row = r;
            if (dot_class != "") {
                dot.remove_css_class (dot_class);
            }
            dot_class = r.is_missing ? "sg-wt-missing" : "sg-wt-" + r.color;
            dot.add_css_class (dot_class);
            folder_lbl.label = r.folder;
            if (r.is_current) {
                folder_lbl.add_css_class ("sg-wt-current");
            } else {
                folder_lbl.remove_css_class ("sg-wt-current");
            }
            if (r.is_missing) {
                add_css_class ("sg-wt-missing");
            } else {
                remove_css_class ("sg-wt-missing");
            }
            branch_lbl.label = r.is_detached ? _("detached at %s").printf (r.branch_label) : r.branch_label;
            path_lbl.label = r.path;
            tooltip_text = r.path;
            rebuild_badges ();
            badge_sig = r.notify["badge-text"].connect (on_badges_changed);
        }

        public override void dispose () {
            unbind ();      // the row outlives this widget (popover rows are rebuilt on every filter)
            base.dispose ();
        }

        public void unbind () {
            if (row != null && badge_sig != 0) {
                row.disconnect (badge_sig);
            }
            badge_sig = 0;
            row = null;
        }

        private void on_badges_changed () {
            rebuild_badges ();
        }

        private void rebuild_badges () {
            Gtk.Widget? child;
            while ((child = badge_box.get_first_child ()) != null) {
                badge_box.remove (child);
            }
            if (row == null) {
                return;
            }
            foreach (var b in row.badges) {
                var lbl = new Gtk.Label (b.text);
                lbl.add_css_class ("sg-wt-badge");
                lbl.add_css_class ("sg-wt-badge-" + b.kind);
                badge_box.append (lbl);
            }
            badge_box.visible = row.badges.size > 0;
            AccessibilityHelper.set_accessible_label (this, accessible_text (row));
        }

        /** "smartgit-login, branch login, current 3 ✎", for screen readers. */
        public static string accessible_text (WorktreeRow r) {
            string branch = r.is_detached ? _("detached at %s").printf (r.branch_label) : _("branch %s").printf (r.branch_label);
            string s = "%s, %s".printf (r.folder, branch);
            return r.badge_text != "" ? "%s, %s".printf (s, r.badge_text) : s;
        }

        /** A list factory of WorktreeRowWidget for WorktreeRow items. */
        public static Gtk.SignalListItemFactory factory () {
            var f = new Gtk.SignalListItemFactory ();
            f.setup.connect ((obj) => {
                var li = (Gtk.ListItem) obj;
                var w = new WorktreeRowWidget ();
                // Unowned: the list item owns the row, so the row must not keep the list item alive.
                w.set_data_full ("nogit-list-item", (void*) li, null);
                li.child = w;
            });
            f.bind.connect ((obj) => {
                var li = (Gtk.ListItem) obj;
                var w = li.child as WorktreeRowWidget;
                var r = li.item as WorktreeRow;
                if (w != null && r != null) {
                    w.bind (r);
                }
            });
            f.unbind.connect ((obj) => {
                var w = ((Gtk.ListItem) obj).child as WorktreeRowWidget;
                if (w != null) {
                    w.unbind ();
                }
            });
            return f;
        }
    }
}
