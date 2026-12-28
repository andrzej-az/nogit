namespace NoGit.UI {

    /**
     * Searchable Keyboard Shortcuts reference window (Ctrl+? / F1).
     * Built on Gtk.Window instead of Gtk.ShortcutsWindow (deprecated in GTK 4.18+).
     */
    public class ShortcutsWindow : Gtk.Window {
        private Gtk.SearchEntry search_entry;
        private Gtk.Box content_box;
        private Gtk.Label empty_label;

        public ShortcutsWindow (Gtk.Window? parent = null) {
            set_title (_("Keyboard Shortcuts — NoGit"));
            set_default_size (760, 560);
            add_css_class ("sg-window");
            if (parent != null) {
                set_transient_for (parent);
            }

            var header = new Gtk.HeaderBar ();
            header.set_show_title_buttons (true);
            var title_lbl = new Gtk.Label (_("Keyboard Shortcuts"));
            title_lbl.add_css_class ("title");
            header.set_title_widget (title_lbl);
            set_titlebar (header);

            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            root.set_margin_top (12);
            root.set_margin_bottom (12);
            root.set_margin_start (16);
            root.set_margin_end (16);

            search_entry = new Gtk.SearchEntry ();
            search_entry.set_placeholder_text (_("Filter shortcuts by action, category, or key…"));
            search_entry.set_hexpand (true);
            AccessibilityHelper.set_accessible_label (search_entry, _("Filter keyboard shortcuts"));
            root.append (search_entry);

            var scroller = new Gtk.ScrolledWindow ();
            scroller.set_vexpand (true);
            scroller.set_hexpand (true);
            scroller.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);

            var wrap = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            content_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 14);
            wrap.append (content_box);

            empty_label = new Gtk.Label (_("No matching keyboard shortcuts."));
            empty_label.add_css_class ("sg-secondary");
            empty_label.set_halign (Gtk.Align.CENTER);
            empty_label.set_margin_top (24);
            empty_label.set_visible (false);
            wrap.append (empty_label);

            scroller.set_child (wrap);
            root.append (scroller);
            set_child (root);

            var self_ref = new WeakObjectRef (this);
            search_entry.search_changed.connect (() => {
                var win = self_ref.get_obj () as ShortcutsWindow;
                if (win != null) {
                    win.rebuild ();
                }
            });

            var esc = new Gtk.ShortcutController ();
            esc.set_scope (Gtk.ShortcutScope.LOCAL);
            var trigger = Gtk.ShortcutTrigger.parse_string ("Escape");
            if (trigger != null) {
                esc.add_shortcut (new Gtk.Shortcut (trigger, new Gtk.NamedAction ("window.close")));
            }
            ((Gtk.Widget) this).add_controller (esc);

            rebuild ();
            search_entry.grab_focus ();
        }

        public string? filter_query {
            get { return search_entry.get_text (); }
            set {
                search_entry.set_text (value ?? "");
                rebuild ();
            }
        }

        public int visible_row_count () {
            int count = 0;
            Gtk.Widget? sec = content_box.get_first_child ();
            while (sec != null) {
                if (sec.get_visible ()) {
                    count += count_listbox_rows (sec);
                }
                sec = sec.get_next_sibling ();
            }
            return count;
        }

        private static int count_listbox_rows (Gtk.Widget root) {
            int n = 0;
            var lb = root as Gtk.ListBox;
            if (lb != null) {
                Gtk.Widget? r = lb.get_first_child ();
                while (r != null) {
                    if (r.get_visible ()) {
                        n++;
                    }
                    r = r.get_next_sibling ();
                }
                return n;
            }
            Gtk.Widget? c = root.get_first_child ();
            while (c != null) {
                n += count_listbox_rows (c);
                c = c.get_next_sibling ();
            }
            return n;
        }

        private void rebuild () {
            Widgets.clear_box (content_box);
            string needle = search_entry.get_text ().strip ().down ();

            var categories = new Gee.ArrayList<string> ();
            var grouped = new Gee.HashMap<string, Gee.ArrayList<ShortcutEntry>> ();
            foreach (var entry in ShortcutRegistry.entries ()) {
                string disp_cat = _ (entry.category);
                string disp_lbl = _ (entry.label);
                string key_label = ShortcutRegistry.format_accel_label (entry.accel);
                string sec_label = (entry.secondary_accel != null)
                    ? ShortcutRegistry.format_accel_label (entry.secondary_accel)
                    : "";
                if (needle != "") {
                    bool matched = disp_lbl.down ().contains (needle)
                        || disp_cat.down ().contains (needle)
                        || entry.label.down ().contains (needle)
                        || entry.category.down ().contains (needle)
                        || key_label.down ().contains (needle)
                        || sec_label.down ().contains (needle)
                        || entry.action.down ().contains (needle);
                    if (!matched) {
                        continue;
                    }
                }
                if (!grouped.has_key (disp_cat)) {
                    categories.add (disp_cat);
                    grouped.set (disp_cat, new Gee.ArrayList<ShortcutEntry> ());
                }
                grouped.get (disp_cat).add (entry);
            }

            empty_label.set_visible (categories.size == 0);
            foreach (var cat in categories) {
                var sec_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
                var cat_lbl = new Gtk.Label (cat);
                cat_lbl.add_css_class ("sg-section-title");
                cat_lbl.set_xalign (0.0f);
                sec_box.append (cat_lbl);

                var list = new Gtk.ListBox ();
                list.set_selection_mode (Gtk.SelectionMode.NONE);
                list.add_css_class ("sg-card");

                foreach (var entry in grouped.get (cat)) {
                    var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
                    row.set_margin_top (6);
                    row.set_margin_bottom (6);
                    row.set_margin_start (10);
                    row.set_margin_end (10);

                    var lbl = new Gtk.Label (_ (entry.label));
                    lbl.set_xalign (0.0f);
                    lbl.set_hexpand (true);
                    row.append (lbl);

                    var keys_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
                    keys_box.set_valign (Gtk.Align.CENTER);
                    append_keycaps (keys_box, ShortcutRegistry.format_accel_label (entry.accel));
                    if (entry.secondary_accel != null) {
                        var or_lbl = new Gtk.Label ("/");
                        or_lbl.add_css_class ("sg-secondary");
                        keys_box.append (or_lbl);
                        append_keycaps (keys_box, ShortcutRegistry.format_accel_label (entry.secondary_accel));
                    }
                    row.append (keys_box);
                    list.append (row);
                }
                sec_box.append (list);
                content_box.append (sec_box);
            }
        }

        private static void append_keycaps (Gtk.Box box, string key_text) {
            var kbd = new Gtk.Label (key_text);
            kbd.add_css_class ("sg-pill-local");
            box.append (kbd);
        }
    }
}
