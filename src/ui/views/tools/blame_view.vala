using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Blame window: annotated document plus the history of the current line. Stage 4.8: bound
     * to a BlameViewModel for the window's file (at its commit, or the working tree).
     */
    public class BlameView : View {
        public BlameViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new BlameViewModel (context.session, context.target);
            install_tools (window, repo_actions, view_model);
            bind (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind (Gtk.Builder builder, Gtk.Window window, BlameViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            var info = builder.get_object ("blame_info_list") as Gtk.ListView;
            var code = builder.get_object ("blame_code_view") as Gtk.TextView;
            var history = builder.get_object ("blame_line_history_list") as Gtk.ListBox;
            var info_ref = new WeakObjectRef (info);
            var code_ref = new WeakObjectRef (code);

            if (info != null) {
                // Virtualised: only the visible lines get row widgets (files can have many thousands).
                var selection = new Gtk.SingleSelection (vm.lines);
                selection.autoselect = false;
                selection.can_unselect = true;
                var factory = new Gtk.SignalListItemFactory ();
                factory.setup.connect (setup_info_row);
                factory.bind.connect (bind_info_row);
                info.set_factory (factory);
                info.set_model (selection);
                selection.notify["selected"].connect (() => {
                    var v = vm_ref.get_obj () as BlameViewModel;
                    uint pos = selection.get_selected ();
                    if (v != null && pos != Gtk.INVALID_LIST_POSITION && v.selected_line != (int) pos + 1) {
                        v.selected_line = (int) pos + 1;
                    }
                });
            }
            if (history != null) {
                Widgets.disable_horizontal_scroll (history);
                history.bind_model (vm.line_history, create_history_row);
            }
            vm.lines.items_changed.connect (() => {
                render_code (code_ref.get_obj () as Gtk.TextView, vm_ref.get_obj () as BlameViewModel);
            });
            vm.notify["highlight"].connect (() => {
                var c = code_ref.get_obj () as Gtk.TextView;
                var v = vm_ref.get_obj () as BlameViewModel;
                if (c != null && v != null) {
                    start_tinting (c, v);
                }
            });
            vm.notify["selected-line"].connect (() => {
                follow_selection (info_ref.get_obj () as Gtk.ListView, code_ref.get_obj () as Gtk.TextView,
                                  vm_ref.get_obj () as BlameViewModel);
            });
            render_code (code, vm);
            follow_selection (info, code, vm);

            // Highlight mode toggles.
            var age = builder.get_object ("blame_highlight_age_btn") as Gtk.ToggleButton;
            var author = builder.get_object ("blame_highlight_author_btn") as Gtk.ToggleButton;
            var changes = builder.get_object ("blame_highlight_changes_btn") as Gtk.ToggleButton;
            if (age != null) {
                age.set_active (vm.highlight == BlameHighlight.AGE);
                age.toggled.connect ((b) => {
                    var v = vm_ref.get_obj () as BlameViewModel;
                    if (v != null && b.get_active ()) {
                        v.highlight = BlameHighlight.AGE;
                    }
                });
            }
            if (author != null) {
                author.toggled.connect ((b) => {
                    var v = vm_ref.get_obj () as BlameViewModel;
                    if (v != null && b.get_active ()) {
                        v.highlight = BlameHighlight.AUTHOR;
                    }
                });
            }
            if (changes != null) {
                changes.set_sensitive (false);   // "changes since a commit" needs a commit picker (later)
            }
            connect_button (builder, "blame_prev_change_btn", vm_ref, 0);
            connect_button (builder, "blame_next_change_btn", vm_ref, 1);
            connect_button (builder, "blame_parent_btn", vm_ref, 2);
            var inv_btn = builder.get_object ("blame_investigate_btn") as Gtk.Button;
            if (inv_btn != null) {
                var w_ref = new WeakWindowRef (window);
                inv_btn.clicked.connect (() => {
                    var w = w_ref.get_window ();
                    var v = vm_ref.get_obj () as BlameViewModel;
                    if (w != null && v != null && v.path != "") {
                        NoGit.Core.Oid? at = v.revision != null ? NoGit.Core.Oid.parse (v.revision) : null;
                        int line = v.selected_line > 0 ? v.selected_line : 1;
                        ToolActions.open (w, "investigate", new FileTarget (v.path, null, at, false, false, line, line));
                    }
                });
            }
            var view_commit = builder.get_object ("blame_view_commit_btn") as Gtk.Widget;
            if (view_commit != null) {
                view_commit.set_sensitive (false);   // commit navigation from blame comes later
            }

            vm.bind_property ("window-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
            CompareEditorView.bind_text (builder, "blame_title_label", vm, "window-title");
            CompareEditorView.bind_text (builder, "blame_summary_label", vm, "summary-text");
            CompareEditorView.bind_text (builder, "blame_document_commit_label", vm, "revision-label");
            CompareEditorView.bind_text (builder, "blame_current_line_label", vm, "current-line-text");
            CompareEditorView.bind_text (builder, "blame_history_summary_label", vm, "history-summary");
            CompareEditorView.bind_text (builder, "blame_status_path_label", vm, "path");
            CompareEditorView.bind_text (builder, "blame_status_right_label", vm, "status-text");
            var doc = builder.get_object ("blame_document_label") as Gtk.Label;
            if (doc != null) {
                vm.bind_property ("path", doc, "label", GLib.BindingFlags.SYNC_CREATE, document_text);
            }
            var hist_line = builder.get_object ("blame_history_line_label") as Gtk.Label;
            if (hist_line != null) {
                vm.bind_property ("selected-line", hist_line, "label", GLib.BindingFlags.SYNC_CREATE, line_text);
            }
            var vc_label = builder.get_object ("blame_view_commit_label") as Gtk.Label;
            if (vc_label != null) {
                vm.bind_property ("selected-commit-id", vc_label, "label", GLib.BindingFlags.SYNC_CREATE, view_commit_text);
            }
            attach_large_file_bar (builder, window, vm);
        }

        private static void attach_large_file_bar (Gtk.Builder builder, Gtk.Window window, BlameViewModel vm) {
            var paned = builder.get_object ("blame_doc_paned") as Gtk.Widget;
            var parent_box = paned != null ? (paned.get_parent () as Gtk.Box) : null;
            if (parent_box == null || paned == null) {
                return;
            }
            var bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            bar.add_css_class ("sg-banner");
            bar.add_css_class ("sg-banner-warning");
            bar.set_margin_start (8);
            bar.set_margin_end (8);
            bar.set_margin_top (4);
            bar.set_margin_bottom (4);
            bar.set_visible (false);

            var lbl = Widgets.make_label ("", "sg-secondary", 0.0f, true, Pango.EllipsizeMode.END);
            bar.append (lbl);

            var show_btn = new Gtk.Button.with_label (_("Show Anyway"));
            var cmp_btn = new Gtk.Button.with_label (_("Open in Compare…"));
            var cancel_btn = new Gtk.Button.with_label (_("Cancel"));
            bar.append (show_btn);
            bar.append (cmp_btn);
            bar.append (cancel_btn);
            parent_box.insert_child_after (bar, paned.get_prev_sibling ());

            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            show_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as BlameViewModel;
                if (v != null) v.show_anyway ();
            });
            cmp_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as BlameViewModel;
                var w = win_ref.get_window ();
                if (v != null && w != null && v.target != null) {
                    ToolActions.open (w, "compare", v.target);
                }
            });
            cancel_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as BlameViewModel;
                if (v != null) v.cancel_load ();
            });

            var bar_ref = new WeakObjectRef (bar);
            var lbl_ref = new WeakObjectRef (lbl);
            var sb_ref = new WeakObjectRef (show_btn);
            var cb_ref = new WeakObjectRef (cmp_btn);
            var xb_ref = new WeakObjectRef (cancel_btn);
            vm.notify["large-file-blocked"].connect (() => {
                sync_blame_bar (vm_ref, bar_ref, lbl_ref, sb_ref, cb_ref, xb_ref);
            });
            vm.notify["loading"].connect (() => {
                sync_blame_bar (vm_ref, bar_ref, lbl_ref, sb_ref, cb_ref, xb_ref);
            });
            vm.notify["large-file-notice"].connect (() => {
                sync_blame_bar (vm_ref, bar_ref, lbl_ref, sb_ref, cb_ref, xb_ref);
            });
            sync_blame_bar (vm_ref, bar_ref, lbl_ref, sb_ref, cb_ref, xb_ref);
        }

        private static void sync_blame_bar (
            WeakObjectRef vm_ref,
            WeakObjectRef bar_ref,
            WeakObjectRef lbl_ref,
            WeakObjectRef sb_ref,
            WeakObjectRef cb_ref,
            WeakObjectRef xb_ref
        ) {
            var v = vm_ref.get_obj () as BlameViewModel;
            var bar = bar_ref.get_obj () as Gtk.Box;
            var lbl = lbl_ref.get_obj () as Gtk.Label;
            var sb = sb_ref.get_obj () as Gtk.Button;
            var cb = cb_ref.get_obj () as Gtk.Button;
            var xb = xb_ref.get_obj () as Gtk.Button;
            if (v == null || bar == null) {
                return;
            }
            if (lbl != null) {
                lbl.set_label (v.large_file_notice ?? (v.loading ? _("Running blame…") : ""));
            }
            bool show_wait = v.large_file_blocked;
            bool show_cancel = v.loading && !v.large_file_blocked;
            if (sb != null) sb.set_visible (show_wait && v.large_file_can_show_anyway);
            if (cb != null) cb.set_visible (show_wait && v.large_file_can_open_compare);
            if (xb != null) xb.set_visible (show_cancel);
            bar.set_visible (show_wait);
        }

        private static void connect_button (Gtk.Builder builder, string id, WeakObjectRef vm_ref, int what) {
            var btn = builder.get_object (id) as Gtk.Button;
            if (btn == null) {
                return;
            }
            btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as BlameViewModel;
                if (v == null) {
                    return;
                }
                switch (what) {
                    case 0: v.prev_change (); break;
                    case 1: v.next_change (); break;
                    default: v.blame_parent (); break;
                }
            });
        }

        private static bool document_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            dst.set_string ("Document — " + (src.get_string () ?? ""));
            return true;
        }

        private static bool line_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            int n = src.get_int ();
            dst.set_string (n > 0 ? _("Line %d").printf (n) : "");
            return true;
        }

        private static bool view_commit_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            string id = src.get_string () ?? "";
            dst.set_string (id != "" ? _("View Commit: %s").printf (id) : _("View Commit"));
            return true;
        }

        /* One info row: commit, status, author, date, line number (filled in bind_info_row). */
        private static void setup_info_row (Gtk.SignalListItemFactory f, GLib.Object obj) {
            var item = (Gtk.ListItem) obj;
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            box.append (Widgets.make_label ("", "sg-secondary", 0.0f, false, null, false, 74));
            box.append (Widgets.make_label ("", "sg-muted", 0.0f, false, null, false, 44));
            box.append (Widgets.make_label ("", null, 0.0f, true, Pango.EllipsizeMode.END));
            box.append (Widgets.make_label ("", "sg-muted", 1.0f, false, null, false, 80));
            box.append (Widgets.make_label ("", "sg-muted", 1.0f, false, null, false, 36));
            item.set_child (box);
        }

        private static void bind_info_row (Gtk.SignalListItemFactory f, GLib.Object obj) {
            var item = (Gtk.ListItem) obj;
            var line = item.get_item () as BlameLineRow;
            var box = item.get_child () as Gtk.Box;
            if (line == null || box == null) {
                return;
            }
            var id = (Gtk.Label) box.get_first_child ();
            var status = (Gtk.Label) id.get_next_sibling ();
            var author = (Gtk.Label) status.get_next_sibling ();
            var date = (Gtk.Label) author.get_next_sibling ();
            var number = (Gtk.Label) date.get_next_sibling ();
            id.set_label (line.uncommitted ? "uncommitted" : line.short_id);
            if (line.uncommitted) {
                id.add_css_class ("sg-badge-ahead");
            } else {
                id.remove_css_class ("sg-badge-ahead");
            }
            status.set_label (line.status);
            author.set_label (line.author);
            date.set_label (line.date_text);
            number.set_label (line.line_no.to_string ());
            if (line.line_no % 2 == 0) {
                box.add_css_class ("sg-row-alt");
            } else {
                box.remove_css_class ("sg-row-alt");
            }
        }

        private static Gtk.Widget create_history_row (GLib.Object obj) {
            var rev = (LineRevision) obj;
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            box.append (Widgets.make_pill (rev.short_id, rev.uncommitted ? "sg-badge-ahead" : "sg-pill-local", 88));
            box.append (Widgets.make_label (rev.date_text, "sg-muted", 0.0f, false, null, false, 100));
            box.append (Widgets.make_label (rev.author, "sg-secondary", 0.0f, false, null, false, 130));
            string text = rev.summary != "" ? "%s — %s".printf (rev.text.strip (), rev.summary) : rev.text.strip ();
            box.append (Widgets.make_label (text, null, 0.0f, true, Pango.EllipsizeMode.END));
            row.set_child (box);
            return row;
        }

        /* Lines tinted per main-loop turn: long files are tinted in steps so the window stays responsive. */
        private const int TINT_CHUNK = 1500;
        private const string TINT_GEN_KEY = "nogit-blame-tint-gen";

        /* Code with line numbers, tinted by age (newer = stronger) or by author. */
        private static void render_code (Gtk.TextView? view, BlameViewModel? vm) {
            if (view == null || vm == null) {
                return;
            }
            var buf = view.get_buffer ();
            var sb = new GLib.StringBuilder ();
            uint n = vm.lines.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var line = (BlameLineRow) vm.lines.get_item (i);
                sb.append ("%4d  ".printf (line.line_no)).append (line.text);
                if (i + 1 < n) {
                    sb.append_c ('\n');
                }
            }
            buf.set_text (sb.str, -1);
            start_tinting (view, vm);
        }

        /* Tints the first chunk now (the visible top of the file), the rest from idle callbacks. */
        private static void start_tinting (Gtk.TextView view, BlameViewModel vm) {
            int gen = view.get_data<int> (TINT_GEN_KEY) + 1;
            view.set_data<int> (TINT_GEN_KEY, gen);
            var buf = view.get_buffer ();
            Gtk.TextIter s;
            Gtk.TextIter e;
            buf.get_bounds (out s, out e);
            foreach (var t in tint_tags (buf)) {
                buf.remove_tag (t, s, e);
            }
            int next = tint_lines (view, vm, 0, TINT_CHUNK);
            if (next < 0) {
                return;
            }
            var view_ref = new WeakObjectRef (view);
            var vm_ref = new WeakObjectRef (vm);
            GLib.Idle.add (() => {
                var v = view_ref.get_obj () as Gtk.TextView;
                var m = vm_ref.get_obj () as BlameViewModel;
                if (v == null || m == null || v.get_data<int> (TINT_GEN_KEY) != gen) {
                    return GLib.Source.REMOVE;   // closed, or a newer render took over
                }
                next = tint_lines (v, m, next, TINT_CHUNK);
                return next < 0 ? GLib.Source.REMOVE : GLib.Source.CONTINUE;
            }, GLib.Priority.LOW);
        }

        /* Tints `count` lines from `first`; returns the next line to tint, or -1 when done. */
        private static int tint_lines (Gtk.TextView view, BlameViewModel vm, int first, int count) {
            var buf = view.get_buffer ();
            var number_tag = tag (buf, "blame-line-no", null, "#a0a0a0");
            int n = (int) vm.lines.get_n_items ();
            int last = int.min (n, first + count);
            for (int i = first; i < last; i++) {
                var line = (BlameLineRow) vm.lines.get_item (i);
                Gtk.TextIter start;
                Gtk.TextIter num_end;
                Gtk.TextIter end;
                buf.get_iter_at_line (out start, i);
                num_end = start;
                num_end.forward_chars (6);
                end = start;
                if (!end.ends_line ()) {
                    end.forward_to_line_end ();
                }
                buf.apply_tag (number_tag, start, num_end);
                string? bg = tint_of (line, vm.highlight);
                if (bg != null) {
                    buf.apply_tag (tag (buf, "blame-tint-" + bg, bg, null), start, end);
                }
            }
            return last < n ? last : -1;
        }

        private static Gee.List<Gtk.TextTag> tint_tags (Gtk.TextBuffer buf) {
            var result = new Gee.ArrayList<Gtk.TextTag> ();
            buf.get_tag_table ().foreach ((t) => {
                if (t.name != null && t.name.has_prefix ("blame-tint-")) {
                    result.add (t);
                }
            });
            return result;
        }

        private static string? tint_of (BlameLineRow line, BlameHighlight mode) {
            if (mode == BlameHighlight.AUTHOR) {
                if (line.author_index < 0) {
                    return "#3a3428";
                }
                string color = Renderers.GRAPH_LANE_COLORS[line.author_index % Renderers.GRAPH_LANE_COLORS.length];
                return color + "38";   // ~22 % alpha
            }
            if (line.uncommitted || line.age <= 0.10) {
                return "#3a3428";
            }
            return line.age <= 0.35 ? "#2b2822" : null;
        }

        private static Gtk.TextTag tag (Gtk.TextBuffer buf, string name, string? bg, string? fg) {
            var existing = buf.get_tag_table ().lookup (name);
            if (existing != null) {
                return existing;
            }
            var t = new Gtk.TextTag (name);
            if (bg != null) {
                var rgba = Gdk.RGBA ();
                rgba.parse (bg);
                t.paragraph_background_rgba = rgba;
            }
            if (fg != null) {
                var rgba = Gdk.RGBA ();
                rgba.parse (fg);
                t.foreground_rgba = rgba;
            }
            buf.get_tag_table ().add (t);
            return t;
        }

        private static void follow_selection (Gtk.ListView? info, Gtk.TextView? code, BlameViewModel? vm) {
            if (vm == null || vm.selected_line < 1) {
                return;
            }
            var selection = info != null ? info.get_model () as Gtk.SingleSelection : null;
            if (selection != null && selection.get_selected () != (uint) (vm.selected_line - 1)) {
                selection.set_selected ((uint) (vm.selected_line - 1));
                if (info.get_mapped ()) {   // before mapping it would lay out the list early
                    info.scroll_to ((uint) (vm.selected_line - 1), Gtk.ListScrollFlags.NONE, null);
                }
            }
            if (code != null) {
                var buf = code.get_buffer ();
                var current_tag = tag (buf, "blame-current", null, null);
                current_tag.weight = Pango.Weight.BOLD;
                Gtk.TextIter s;
                Gtk.TextIter e;
                buf.get_bounds (out s, out e);
                buf.remove_tag (current_tag, s, e);
                Gtk.TextIter ls;
                buf.get_iter_at_line (out ls, vm.selected_line - 1);
                var le = ls;
                if (!le.ends_line ()) {
                    le.forward_to_line_end ();
                }
                buf.apply_tag (current_tag, ls, le);
                if (code.get_mapped ()) {
                    code.scroll_to_iter (ls, 0.0, false, 0.0, 0.0);
                }
            }
        }

        private static void install_tools (Gtk.Window window, GLib.SimpleActionGroup repo_actions,
                                           BlameViewModel view_model) {
            var vm_act_ref = new WeakObjectRef (view_model);
            ToolActions.install (window, repo_actions, () => {
                var v = vm_act_ref.get_obj () as BlameViewModel;
                if (v == null || v.path == "") {
                    return null;
                }
                NoGit.Core.Oid? at = null;
                if (v.revision != null) {
                    at = NoGit.Core.Oid.parse (v.revision);
                }
                int line = v.selected_line > 0 ? v.selected_line : 1;
                return new FileTarget (v.path, null, at, false, false, line, line);
            });
        }
    }
}
