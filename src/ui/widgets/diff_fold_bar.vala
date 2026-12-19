namespace NoGit.UI {

    /**
     * Inline bar placed in the vertical gap above (or below) a folded run of unchanged lines
     * in a diff text view. Lets the user reveal 20 lines from above/below or expand the fold.
     */
    public class DiffFoldBar : Gtk.Box {
        public const int HEIGHT = 24;
        public const int REVEAL_STEP = NoGit.ViewModels.DiffFolds.REVEAL_STEP;

        public signal void reveal_above ();
        public signal void expand_all ();
        public signal void reveal_below ();

        /** Index of the fold in the view model's visible fold list for the current mode. */
        public int fold_index { get; set; default = -1; }

        private Gtk.Label count_lbl;
        private Gtk.Button up_btn;
        private Gtk.Button show_btn;
        private Gtk.Button down_btn;

        public DiffFoldBar (int hidden_count) {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 6);
            add_css_class ("sg-diff-fold-bar");
            set_size_request (-1, HEIGHT);
            set_valign (Gtk.Align.START);
            set_halign (Gtk.Align.FILL);

            var icon = new Gtk.Image.from_icon_name ("view-more-symbolic");
            icon.add_css_class ("sg-muted");
            icon.set_pixel_size (14);
            append (icon);

            count_lbl = new Gtk.Label ("");
            count_lbl.add_css_class ("sg-muted");
            count_lbl.set_xalign (0.0f);
            append (count_lbl);

            up_btn = new Gtk.Button.with_label ("▲");
            up_btn.add_css_class ("flat");
            up_btn.add_css_class ("sg-diff-fold-btn");
            up_btn.set_tooltip_text (_("Reveal 20 lines above"));
            AccessibilityHelper.set_accessible_label_and_description (
                up_btn,
                _("Reveal 20 lines above"),
                _("Expand 20 hidden lines at the top of this fold")
            );
            up_btn.clicked.connect (() => reveal_above ());
            append (up_btn);

            show_btn = new Gtk.Button.with_label (_("show"));
            show_btn.add_css_class ("flat");
            show_btn.add_css_class ("sg-diff-fold-btn");
            show_btn.set_tooltip_text (_("Show all hidden lines"));
            show_btn.clicked.connect (() => expand_all ());
            append (show_btn);

            down_btn = new Gtk.Button.with_label ("▼");
            down_btn.add_css_class ("flat");
            down_btn.add_css_class ("sg-diff-fold-btn");
            down_btn.set_tooltip_text (_("Reveal 20 lines below"));
            AccessibilityHelper.set_accessible_label_and_description (
                down_btn,
                _("Reveal 20 lines below"),
                _("Expand 20 hidden lines at the bottom of this fold")
            );
            down_btn.clicked.connect (() => reveal_below ());
            append (down_btn);

            update_count (hidden_count);
        }

        public void update_count (int hidden_count) {
            count_lbl.set_label (ngettext ("%d line hidden", "%d lines hidden", hidden_count).printf (hidden_count));
            string show_name = ngettext ("Show %d hidden line", "Show %d hidden lines", hidden_count).printf (hidden_count);
            AccessibilityHelper.set_accessible_label (show_btn, show_name);
        }
    }
}
