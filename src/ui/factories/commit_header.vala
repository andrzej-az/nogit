using NoGit.Core;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Renders the Commit panel's header for a commit: linked SHAs (commit, parents, children),
     * author and date, the message, and the branches and tags at or containing the commit.
     * A SHA link selects that commit in the graph; right-clicking one offers to copy it.
     */
    public class CommitHeader : GLib.Object {
        /** Action group installed on the header box; holds `copy_text` (string). */
        public const string ACTION_PREFIX = "commitheader";
        private const string COMMIT_URI = "commit:";
        private const string REF_URI = "ref:";
        private const string SPANS_KEY = "nogit-link-spans";

        /* Byte range of one link in a label's text. */
        private class Span : GLib.Object {
            public int start;
            public int end;
            public string uri;
        }

        /** Adds the header's actions to `box` (once). */
        public static void install_actions (Gtk.Box box) {
            var group = new GLib.SimpleActionGroup ();
            var copy_text = new GLib.SimpleAction ("copy_text", GLib.VariantType.STRING);
            var box_ref = new WeakObjectRef (box);
            copy_text.activate.connect ((p) => {
                var b = box_ref.get_obj () as Gtk.Widget;
                if (b != null && p != null && p.get_string () != "") {
                    b.get_clipboard ().set_text (p.get_string ());
                }
            });
            group.add_action (copy_text);
            box.insert_action_group (ACTION_PREFIX, group);
        }

        public static void render (Gtk.Box box, CommitDetailsViewModel d) {
            Widgets.clear_box (box);
            var d_ref = new WeakObjectRef (d);

            var top_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            var avatar = Widgets.make_label (d.initials, "sg-avatar", 0.5f);
            avatar.set_size_request (40, 40);
            avatar.set_valign (Gtk.Align.START);
            avatar.set_halign (Gtk.Align.CENTER);
            top_row.append (avatar);

            var meta_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            meta_col.set_hexpand (true);

            var title = new LinkLine (d_ref);
            /* TRANSLATORS: followed by a short commit SHA, e.g. "Commit 86fd61a8". */
            title.text (_("Commit") + " ");
            title.commit (Oid (d.full_id));
            meta_col.append (title.build (null));

            /* TRANSLATORS: "by <author name>, <date>". */
            var byline = Widgets.make_label (_("by %s, %s").printf (d.author, d.date_full), "sg-secondary",
                                             0.0f, false, null, true);
            byline.set_wrap_mode (Pango.WrapMode.WORD_CHAR);
            if (d.author_email != "") {
                byline.set_tooltip_text ("%s <%s>".printf (d.author, d.author_email));
            }
            meta_col.append (byline);

            if (d.parent_oids.size == 0) {
                meta_col.append (Widgets.make_label (_("root commit"), "sg-muted"));
            } else {
                meta_col.append (oid_line (d_ref, ngettext ("parent", "parents", (ulong) d.parent_oids.size), d.parent_oids));
            }
            if (d.child_oids.size > 0) {
                meta_col.append (oid_line (d_ref, ngettext ("child", "children", (ulong) d.child_oids.size), d.child_oids));
            }
            top_row.append (meta_col);
            box.append (top_row);

            string subject_text;
            string body_text;
            split_message (d.message, out subject_text, out body_text);
            var subject = Widgets.make_label (subject_text, "sg-commit-subject", 0.0f, false, null, true);
            subject.set_wrap_mode (Pango.WrapMode.WORD_CHAR);
            subject.set_selectable (true);
            subject.set_margin_top (6);
            box.append (subject);
            if (body_text != "") {
                var body = Widgets.make_label (body_text, null, 0.0f, false, null, true);
                body.set_wrap_mode (Pango.WrapMode.WORD_CHAR);
                body.set_selectable (true);
                box.append (body);
            }

            var refs_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            refs_col.set_margin_top (6);
            if (d.branch_names.size > 0) {
                refs_col.append (names_line (ngettext ("branch", "branches", (ulong) d.branch_names.size), d.branch_names));
            }
            if (d.tag_names.size > 0) {
                refs_col.append (names_line (ngettext ("tag", "tags", (ulong) d.tag_names.size), d.tag_names));
            }
            if (d.containing_branches.size > 0) {
                var line = new LinkLine (d_ref);
                line.muted (ngettext ("on branch", "on branches", (ulong) d.containing_branches.size) + " ");
                for (int i = 0; i < d.containing_branches.size; i++) {
                    if (i > 0) {
                        line.text (", ");
                    }
                    var r = d.containing_branches.get (i);
                    line.link (r.short_name, REF_URI + r.full_name, r.full_name);
                }
                refs_col.append (line.build (null, true));
            }
            if (refs_col.get_first_child () != null) {
                box.append (refs_col);
            }
        }

        private static Gtk.Widget oid_line (WeakObjectRef d_ref, string prefix, Gee.List<Oid?> oids) {
            var line = new LinkLine (d_ref);
            line.muted (prefix + " ");
            for (int i = 0; i < oids.size; i++) {
                if (i > 0) {
                    line.text (", ");
                }
                line.commit (oids.get (i));
            }
            return line.build (null);
        }

        private static Gtk.Widget names_line (string prefix, Gee.List<string> names) {
            var sb = new GLib.StringBuilder ();
            sb.append ("<span alpha=\"70%\">%s</span> ".printf (GLib.Markup.escape_text (prefix)));
            for (int i = 0; i < names.size; i++) {
                if (i > 0) {
                    sb.append (", ");
                }
                sb.append (GLib.Markup.escape_text (names.get (i)));
            }
            var lbl = Widgets.make_label ("", null, 0.0f, false, null, true);
            lbl.set_wrap_mode (Pango.WrapMode.WORD_CHAR);
            lbl.set_markup (sb.str);
            // Names can be selected and copied (Ctrl+C or the label's own menu).
            lbl.set_selectable (true);
            return lbl;
        }

        /* Subject (first line) and the body after it, both stripped. */
        internal static void split_message (string message, out string subject, out string body) {
            int nl = message.index_of_char ('\n');
            if (nl < 0) {
                subject = message.strip ();
                body = "";
            } else {
                subject = message.substring (0, nl).strip ();
                body = message.substring (nl + 1).strip ();
            }
        }

        /* Follows a link: a commit or a branch tip is selected in the graph. */
        private static bool follow (WeakObjectRef d_ref, string uri) {
            var d = d_ref.get_obj () as CommitDetailsViewModel;
            var g = d != null ? d.graph : null;
            if (g == null) {
                return true;
            }
            Oid? target = null;
            if (uri.has_prefix (COMMIT_URI)) {
                target = Oid (uri.substring (COMMIT_URI.length));
            } else if (uri.has_prefix (REF_URI) && d.session.refs != null) {
                string name = uri.substring (REF_URI.length);
                foreach (var r in d.session.refs) {
                    if (r.full_name == name) {
                        target = r.peeled;
                        break;
                    }
                }
            }
            if (target != null) {
                g.go_to_commit_async.begin (target);
            }
            return true;
        }

        /**
         * URI of the link under (`x`, `y`) in a header label (widget coordinates): "commit:<sha>"
         * or "ref:<full name>"; null off the links.
         */
        public static string? link_uri_at (Gtk.Label lbl, double x, double y) {
            var spans = lbl.get_data<Gee.List<Span>> (SPANS_KEY);
            if (spans == null) {
                return null;
            }
            int ox;
            int oy;
            lbl.get_layout_offsets (out ox, out oy);
            int index;
            int trailing;
            bool inside = lbl.get_layout ().xy_to_index (
                (int) ((x - ox) * Pango.SCALE), (int) ((y - oy) * Pango.SCALE), out index, out trailing
            );
            if (!inside) {
                return null;
            }
            foreach (var s in spans) {
                if (index >= s.start && index < s.end) {
                    return s.uri;
                }
            }
            return null;
        }

        /** Context menu for the link at `uri` (Copy SHA, Copy Full SHA); null when it has none. */
        public static GLib.Menu? menu_for (string uri) {
            if (!uri.has_prefix (COMMIT_URI)) {
                return null;
            }
            var oid = Oid (uri.substring (COMMIT_URI.length));
            var menu = new GLib.Menu ();
            var copy_short = new GLib.MenuItem (_("Copy SHA"), null);
            copy_short.set_action_and_target_value (ACTION_PREFIX + ".copy_text", new GLib.Variant.string (oid.short_hex ()));
            menu.append_item (copy_short);
            var copy_full = new GLib.MenuItem (_("Copy Full SHA"), null);
            copy_full.set_action_and_target_value (ACTION_PREFIX + ".copy_text", new GLib.Variant.string (oid.hex));
            menu.append_item (copy_full);
            return menu;
        }

        /**
         * One wrapping label made of plain and linked runs. Keeps each link's byte range in the
         * label's text, so a right-click can tell which link is under the pointer (GtkLabel only
         * reports the focused link).
         */
        private class LinkLine : GLib.Object {
            private WeakObjectRef d_ref;
            private GLib.StringBuilder markup = new GLib.StringBuilder ();
            private int plain_len = 0;
            private Gee.ArrayList<Span> spans = new Gee.ArrayList<Span> ();

            public LinkLine (WeakObjectRef d_ref) {
                this.d_ref = d_ref;
            }

            public void text (string s) {
                markup.append (GLib.Markup.escape_text (s));
                plain_len += s.length;
            }

            public void muted (string s) {
                markup.append ("<span alpha=\"70%\">%s</span>".printf (GLib.Markup.escape_text (s)));
                plain_len += s.length;
            }

            public void link (string label, string uri, string? tooltip) {
                var span = new Span ();
                span.start = plain_len;
                span.end = plain_len + label.length;
                span.uri = uri;
                spans.add (span);
                markup.append ("<a href=\"%s\"%s>%s</a>".printf (
                    GLib.Markup.escape_text (uri),
                    tooltip != null ? " title=\"%s\"".printf (GLib.Markup.escape_text (tooltip)) : "",
                    GLib.Markup.escape_text (label)
                ));
                plain_len += label.length;
            }

            public void commit (Oid oid) {
                link (oid.short_hex (), COMMIT_URI + oid.hex, oid.hex);
            }

            /* `selectable`: the text can be selected and copied; links still follow on click. */
            public Gtk.Label build (string? css_class, bool selectable = false) {
                var lbl = Widgets.make_label ("", css_class, 0.0f, false, null, true);
                lbl.set_selectable (selectable);
                lbl.set_wrap_mode (Pango.WrapMode.WORD_CHAR);
                lbl.add_css_class ("sg-link-label");
                lbl.set_markup (markup.str);
                var d_ref_local = d_ref;
                lbl.activate_link.connect ((uri) => {
                    return follow (d_ref_local, uri);
                });

                // Capture phase, claimed over a link: GtkLabel's own link menu ("Copy Link Address")
                // never opens. Off the links a selectable label keeps its Copy / Select All menu.
                var gesture = new Gtk.GestureClick ();
                gesture.set_button (Gdk.BUTTON_SECONDARY);
                gesture.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
                var lbl_ref = new WeakObjectRef (lbl);
                lbl.set_data<Gee.List<Span>> (SPANS_KEY, spans);
                gesture.pressed.connect ((g, n, x, y) => {
                    var l = lbl_ref.get_obj () as Gtk.Label;
                    if (l == null) {
                        return;
                    }
                    string? uri = link_uri_at (l, x, y);
                    if (uri == null && l.get_selectable ()) {
                        g.set_state (Gtk.EventSequenceState.DENIED);
                        return;
                    }
                    g.set_state (Gtk.EventSequenceState.CLAIMED);
                    var menu = uri != null ? menu_for (uri) : null;
                    if (menu != null) {
                        ContextMenu.popup_at (l, menu, x, y);
                    }
                });
                lbl.add_controller (gesture);
                return lbl;
            }
        }
    }
}
