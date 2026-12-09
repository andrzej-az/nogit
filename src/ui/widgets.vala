using NoGit.Fixtures;

namespace NoGit.UI {

    public delegate void DrawAreaCallback (Gtk.DrawingArea area, Cairo.Context cr, int width, int height);

    public class ExtraBranchRow : GLib.Object {
        public string label { get; private set; }
        public string? pill { get; private set; }
        public bool checked { get; private set; }

        public ExtraBranchRow (string label, string? pill = null, bool checked = false) {
            this.label = label;
            this.pill = pill;
            this.checked = checked;
        }
    }

    public class Widgets : GLib.Object {

        private static Gee.HashMap<string, string>? _palette = null;

        private static string pal (string key, string fallback) {
            if (_palette == null) {
                _palette = Theme.load_palette ();
            }
            if (_palette.has_key (key)) {
                return _palette.get (key);
            }
            return fallback;
        }

        public static void clear_listbox (Gtk.ListBox? listbox) {
            if (listbox == null) {
                return;
            }
            Gtk.Widget? child = listbox.get_first_child ();
            while (child != null) {
                listbox.remove (child);
                child = listbox.get_first_child ();
            }
        }

        public static void clear_box (Gtk.Box? box) {
            if (box == null) {
                return;
            }
            Gtk.Widget? child = box.get_first_child ();
            while (child != null) {
                box.remove (child);
                child = box.get_first_child ();
            }
        }

        public static void select_row (Gtk.ListBox? listbox, int index = 0) {
            if (listbox == null) {
                return;
            }
            Gtk.Widget? child = listbox.get_first_child ();
            while (child != null) {
                child.remove_css_class ("sg-card");
                child.remove_css_class ("selected");
                child = child.get_next_sibling ();
            }
            var row = listbox.get_row_at_index (index);
            if (row != null) {
                listbox.select_row (row);
            }
        }

        public static void select_listview_item (Gtk.ListView? list, int index = 0) {
            if (list == null || index < 0) {
                return;
            }
            var sel = list.get_model ();
            if (sel == null || (uint) index >= sel.get_n_items ()) {
                return;
            }
            sel.select_item ((uint) index, true);
        }

        public static Gtk.DrawingArea make_lane_swatch (string color_hex, bool is_head = false) {
            var swatch = new Gtk.DrawingArea ();
            AccessibilityHelper.mark_presentation (swatch);
            swatch.set_content_width (12);
            swatch.set_content_height (12);
            swatch.set_valign (Gtk.Align.CENTER);
            swatch.set_draw_func ((area, cr, width, height) => {
                Renderers.draw_lane_swatch (cr, width, height, color_hex, is_head);
            });
            return swatch;
        }

        public static void disable_horizontal_scroll (Gtk.Widget? widget) {
            Gtk.Widget? cur = (widget != null) ? widget.get_parent () : null;
            while (cur != null) {
                var sw = cur as Gtk.ScrolledWindow;
                if (sw != null) {
                    sw.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
                    break;
                }
                cur = cur.get_parent ();
            }
        }

        public static Gtk.Box make_pill (
            string text,
            string css_class,
            int width_request = -1,
            Pango.EllipsizeMode? ellipsize = null,
            int max_width_chars = -1
        ) {
            var wrapper = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            wrapper.set_valign (Gtk.Align.CENTER);
            if (width_request >= 0) {
                wrapper.set_size_request (width_request, -1);
            }
            var lbl = new Gtk.Label (text);
            lbl.set_valign (Gtk.Align.CENTER);
            lbl.set_halign (Gtk.Align.START);
            if (ellipsize != null) {
                lbl.set_ellipsize (ellipsize);
            }
            if (max_width_chars >= 0) {
                lbl.set_max_width_chars (max_width_chars);
            }
            lbl.add_css_class (css_class);
            wrapper.append (lbl);
            return wrapper;
        }

        public static Gtk.Label make_label (
            string text,
            string? css_class = null,
            float xalign = 0.0f,
            bool hexpand = false,
            Pango.EllipsizeMode? ellipsize = null,
            bool wrap = false,
            int width_request = -1,
            int width_chars = -1
        ) {
            var lbl = new Gtk.Label (text);
            lbl.set_xalign (xalign);
            lbl.set_hexpand (hexpand);
            lbl.set_wrap (wrap);
            if (ellipsize != null) {
                lbl.set_ellipsize (ellipsize);
            }
            if (width_request >= 0) {
                lbl.set_size_request (width_request, -1);
            }
            if (width_chars >= 0) {
                lbl.set_width_chars (width_chars);
            }
            if (css_class != null && css_class != "") {
                lbl.add_css_class (css_class);
            }
            return lbl;
        }

        public static string state_icon_name (string state) {
            string lower = state.ascii_down ();
            if (lower == "added") {
                return "sg-file-added-symbolic";
            }
            if (lower == "untracked") {
                return "sg-file-untracked-symbolic";
            }
            if (lower == "removed" || lower == "deleted" || lower == "renamed") {
                return "sg-file-removed-symbolic";
            }
            if (lower == "conflict") {
                return "sg-file-conflict-symbolic";
            }
            return "sg-file-modified-symbolic";
        }

        public static string state_css_class (string state) {
            string lower = state.ascii_down ();
            if (lower == "conflict") {
                return "sg-badge-conflict";
            }
            if (lower == "staged" || lower == "added" || lower == "pick") {
                return "sg-badge-pass";
            }
            if (lower == "modified" || lower == "squash") {
                return "sg-badge-ahead";
            }
            if (lower == "untracked") {
                return "sg-pill-remote";
            }
            return "sg-muted";
        }

        public static Gtk.ListBoxRow make_file_row (
            FileEntry file_info,
            int state_width = 74,
            int dir_width_chars = 22,
            int dir_width_request = -1,
            bool show_state = true,
            bool show_checkbox = false,
            bool checked = false,
            bool alt = false
        ) {
            var row = new Gtk.ListBoxRow ();
            if (alt) {
                row.add_css_class ("sg-row-alt");
            }

            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            if (show_checkbox) {
                var chk = new Gtk.CheckButton ();
                chk.set_active (checked);
                box.append (chk);
            }

            string state = file_info.state;
            string icon_name = (file_info.icon_name != "") ? file_info.icon_name : state_icon_name (state);
            var img = new Gtk.Image.from_icon_name (icon_name);
            img.set_pixel_size (14);
            box.append (img);

            var name_lbl = make_label (
                file_info.name,
                null,
                0.0f,
                true,
                Pango.EllipsizeMode.END
            );
            box.append (name_lbl);

            if (show_state) {
                string css = state_css_class (state);
                if (css == "sg-muted") {
                    var state_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                    if (state_width >= 0) {
                        state_box.set_size_request (state_width, -1);
                    }
                    state_box.append (make_label (state, "sg-muted"));
                    box.append (state_box);
                } else {
                    box.append (make_pill (state, css, state_width));
                }
            }

            string rel_dir = file_info.relative_dir;
            var dir_lbl = make_label (
                rel_dir,
                "sg-muted",
                show_state ? 0.0f : 1.0f,
                false,
                Pango.EllipsizeMode.END,
                false,
                dir_width_request,
                dir_width_chars
            );
            box.append (dir_lbl);

            row.set_child (box);
            return row;
        }

        /**
         * Recycled widget slots for virtualised file {@link Gtk.ListView}s (Status lists, Commit
         * files, Stage View, Commit dialog). Shared so scrolling 50,000 rows allocates ~25 rows.
         */
        public class FileRowSlot : GLib.Object {
            public Gtk.Box box { get; private set; }
            public Gtk.CheckButton? check { get; private set; default = null; }
            public Gtk.Image icon { get; private set; }
            public Gtk.Label name_lbl { get; private set; }
            public Gtk.Box? state_wrap { get; private set; default = null; }
            public Gtk.Label? state_lbl { get; private set; default = null; }
            public Gtk.Label sync_lbl { get; private set; }
            public Gtk.Label dir_lbl { get; private set; }
            public string? state_css { get; set; default = null; }
            public GLib.Binding? check_binding { get; set; default = null; }
            public ulong check_toggled_id { get; set; default = 0; }

            public FileRowSlot (
                int state_width = 74,
                int dir_width_chars = 22,
                int dir_width_request = -1,
                bool show_state = true,
                bool show_checkbox = false,
                bool icon_commit_class = false,
                float dir_xalign = -1.0f
            ) {
                box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                if (show_checkbox) {
                    check = new Gtk.CheckButton ();
                    box.append (check);
                }
                icon = new Gtk.Image ();
                icon.set_pixel_size (14);
                if (icon_commit_class) {
                    icon.add_css_class ("sg-commit-file-icon");
                }
                box.append (icon);

                name_lbl = make_label ("", null, 0.0f, true, Pango.EllipsizeMode.END);
                box.append (name_lbl);

                if (show_state) {
                    state_wrap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                    state_wrap.set_valign (Gtk.Align.CENTER);
                    if (state_width >= 0) {
                        state_wrap.set_size_request (state_width, -1);
                    }
                    state_lbl = new Gtk.Label ("");
                    state_lbl.set_valign (Gtk.Align.CENTER);
                    state_lbl.set_halign (Gtk.Align.START);
                    state_wrap.append (state_lbl);
                    box.append (state_wrap);
                }

                sync_lbl = new Gtk.Label ("↕");
                sync_lbl.add_css_class ("sg-sync-arrow");
                sync_lbl.set_visible (false);
                sync_lbl.set_tooltip_text (_("Checked-out commit differs from recorded commit"));
                box.append (sync_lbl);

                float align = (dir_xalign >= 0.0f) ? dir_xalign : (show_state ? 0.0f : 1.0f);
                dir_lbl = make_label (
                    "",
                    "sg-muted",
                    align,
                    false,
                    Pango.EllipsizeMode.END,
                    false,
                    dir_width_request,
                    dir_width_chars
                );
                box.append (dir_lbl);
            }

            public void bind_values (
                string name,
                string state,
                string rel_dir,
                string? custom_icon = null,
                bool alt = false,
                bool out_of_sync = false
            ) {
                if (alt) {
                    box.add_css_class ("sg-row-alt");
                } else {
                    box.remove_css_class ("sg-row-alt");
                }
                string icon_name = (custom_icon != null && custom_icon != "") ? custom_icon : state_icon_name (state);
                icon.set_from_icon_name (icon_name);
                name_lbl.set_label (name);
                sync_lbl.set_visible (out_of_sync);
                if (state_lbl != null) {
                    state_lbl.set_label (state);
                    string next_css = state_css_class (state);
                    if (state_css != null && state_css != next_css) {
                        state_lbl.remove_css_class (state_css);
                    }
                    if (state_css != next_css) {
                        state_lbl.add_css_class (next_css);
                        state_css = next_css;
                    }
                }
                dir_lbl.set_label (rel_dir);
            }
        }

        public static void attach_file_row_slot (Gtk.ListItem item, FileRowSlot slot) {
            slot.box.set_data<Gtk.ListItem> ("nogit-list-item", item);
            slot.box.set_data<FileRowSlot> ("nogit-file-slot", slot);
            item.set_child (slot.box);
        }

        public static FileRowSlot? file_row_slot_of (Gtk.ListItem item) {
            var w = item.get_child ();
            return w != null ? w.get_data<FileRowSlot> ("nogit-file-slot") : null;
        }

        public static Gtk.DrawingArea? bind_drawing_area (
            Gtk.Builder builder,
            string widget_id,
            owned DrawAreaCallback draw_fn
        ) {
            var area = builder.get_object (widget_id) as Gtk.DrawingArea;
            if (area == null) {
                return null;
            }
            area.set_draw_func ((a, cr, w, h) => {
                draw_fn (a, cr, w, h);
            });
            return area;
        }

        private static Gtk.TextTag get_or_create_tag (
            Gtk.TextBuffer buf,
            Gtk.TextTagTable table,
            string name,
            string? bg,
            string? pbg,
            string? fg
        ) {
            var existing = table.lookup (name);
            if (existing != null) {
                return existing;
            }
            var tag = new Gtk.TextTag (name);
            if (bg != null) {
                tag.background = bg;
            }
            if (pbg != null) {
                tag.paragraph_background = pbg;
            }
            if (fg != null) {
                tag.foreground = fg;
            }
            table.add (tag);
            return tag;
        }

        private static Gee.HashMap<string, Gtk.TextTag> ensure_diff_tags (Gtk.TextBuffer buf) {
            var table = buf.get_tag_table ();
            var tags = new Gee.HashMap<string, Gtk.TextTag> ();
            tags.set ("diff-added", get_or_create_tag (buf, table, "diff-added", null, pal ("diff_added_bg", "#364736"), null));
            tags.set ("diff-added-inline", get_or_create_tag (buf, table, "diff-added-inline", pal ("diff_added_inline", "#006600"), null, "#ffffff"));
            tags.set ("diff-modified", get_or_create_tag (buf, table, "diff-modified", null, pal ("diff_modified_bg", "#3a3428"), null));
            tags.set ("diff-modified-inline", get_or_create_tag (buf, table, "diff-modified-inline", pal ("diff_modified_inline", "#805500"), null, "#ffffff"));
            tags.set ("diff-conflict", get_or_create_tag (buf, table, "diff-conflict", null, pal ("diff_conflict_bg", "#80200d"), "#ffffff"));
            tags.set ("diff-removed", get_or_create_tag (buf, table, "diff-removed", null, "#4d1f1a", null));
            tags.set ("diff-hunk", get_or_create_tag (buf, table, "diff-hunk", null, null, "#4fa4d8"));
            tags.set ("line-no", get_or_create_tag (buf, table, "line-no", null, null, pal ("text_muted", "#a0a0a0")));
            tags.set ("blame-meta", get_or_create_tag (buf, table, "blame-meta", null, null, pal ("text_muted", "#a0a0a0")));
            tags.set ("blame-recent", get_or_create_tag (buf, table, "blame-recent", null, "#2b2822", null));
            return tags;
        }

        private static unichar[] string_to_chars (string s) {
            int count = s.char_count ();
            var arr = new unichar[count];
            int idx = 0;
            int i = 0;
            unichar c;
            while (s.get_next_char (ref idx, out c)) {
                arr[i++] = c;
            }
            return arr;
        }

        private static void apply_inline_diff_tags (
            Gtk.TextBuffer buf,
            Gtk.TextTag tag,
            int content_start_offset,
            string text,
            string peer_text
        ) {
            unichar[] a = string_to_chars (text);
            unichar[] b = string_to_chars (peer_text);
            int n = a.length;
            int m = b.length;

            int pref = 0;
            while (pref < n && pref < m && a[pref] == b[pref]) {
                pref++;
            }
            int suf = 0;
            while (pref + suf < n && pref + suf < m && a[n - 1 - suf] == b[m - 1 - suf]) {
                suf++;
            }

            int mid_n = n - pref - suf;
            int mid_m = m - pref - suf;
            if (mid_n <= 0) {
                return;
            }

            if (mid_m <= 0 || mid_n * mid_m > 262144) {
                Gtk.TextIter s_iter;
                Gtk.TextIter e_iter;
                buf.get_iter_at_offset (out s_iter, content_start_offset + pref);
                buf.get_iter_at_offset (out e_iter, content_start_offset + n - suf);
                buf.apply_tag (tag, s_iter, e_iter);
                return;
            }

            int stride = mid_m + 1;
            var dp = new int[(mid_n + 1) * stride];
            for (int i = mid_n - 1; i >= 0; i--) {
                for (int j = mid_m - 1; j >= 0; j--) {
                    if (a[pref + i] == b[pref + j]) {
                        dp[i * stride + j] = dp[(i + 1) * stride + (j + 1)] + 1;
                    } else {
                        int d1 = dp[(i + 1) * stride + j];
                        int d2 = dp[i * stride + (j + 1)];
                        dp[i * stride + j] = (d1 >= d2) ? d1 : d2;
                    }
                }
            }

            bool[] matched = new bool[mid_n];
            int i = 0;
            int j = 0;
            while (i < mid_n && j < mid_m) {
                if (a[pref + i] == b[pref + j]) {
                    matched[i] = true;
                    i++;
                    j++;
                } else if (dp[(i + 1) * stride + j] >= dp[i * stride + (j + 1)]) {
                    i++;
                } else {
                    j++;
                }
            }

            int run_start = -1;
            for (int k = 0; k <= mid_n; k++) {
                bool is_changed = (k < mid_n) && !matched[k];
                if (is_changed && run_start < 0) {
                    run_start = k;
                } else if (!is_changed && run_start >= 0) {
                    Gtk.TextIter s_iter;
                    Gtk.TextIter e_iter;
                    buf.get_iter_at_offset (out s_iter, content_start_offset + pref + run_start);
                    buf.get_iter_at_offset (out e_iter, content_start_offset + pref + k);
                    buf.apply_tag (tag, s_iter, e_iter);
                    run_start = -1;
                }
            }
        }

        private class DiffLineMeta {
            public int line_start;
            public int prefix_chars;
            public int text_chars;
            public string kind;
            public string text;
            public string peer_text;

            public DiffLineMeta (
                int line_start,
                int prefix_chars,
                int text_chars,
                string kind,
                string text,
                string peer_text
            ) {
                this.line_start = line_start;
                this.prefix_chars = prefix_chars;
                this.text_chars = text_chars;
                this.kind = kind;
                this.text = text;
                this.peer_text = peer_text;
            }
        }

        public static void populate_diff_side (
            Gtk.TextView? view,
            Gee.List<DiffLine> lines,
            Gee.List<DiffLine>? peer_lines = null,
            bool is_right_side = false
        ) {
            if (view == null) {
                return;
            }
            var buf = view.get_buffer ();
            var tags = ensure_diff_tags (buf);

            var sb = new StringBuilder ();
            var meta = new Gee.ArrayList<DiffLineMeta> ();
            int offset = 0;

            for (int idx = 0; idx < lines.size; idx++) {
                var item = lines.get (idx);
                string prefix = (item.kind == "empty") ? "     " : "%3d  ".printf (item.line_no);
                int prefix_chars = prefix.char_count ();
                int text_chars = item.text.char_count ();
                sb.append (prefix);
                sb.append (item.text);
                int line_chars = prefix_chars + text_chars;
                if (idx < lines.size - 1) {
                    sb.append_c ('\n');
                    line_chars += 1;
                }
                string peer_text = "";
                if (peer_lines != null && idx < peer_lines.size) {
                    var peer = peer_lines.get (idx);
                    if (peer.kind == "modified" && item.kind == "modified") {
                        peer_text = peer.text;
                    }
                }
                meta.add (new DiffLineMeta (offset, prefix_chars, text_chars, item.kind, item.text, peer_text));
                offset += line_chars;
            }

            buf.set_text (sb.str, -1);

            foreach (var m in meta) {
                Gtk.TextIter s_iter;
                Gtk.TextIter p_end;
                Gtk.TextIter l_end;
                buf.get_iter_at_offset (out s_iter, m.line_start);
                buf.get_iter_at_offset (out p_end, m.line_start + m.prefix_chars);
                buf.get_iter_at_offset (out l_end, m.line_start + m.prefix_chars + m.text_chars);

                if (m.prefix_chars > 0) {
                    buf.apply_tag (tags.get ("line-no"), s_iter, p_end);
                }

                if (m.kind == "added") {
                    buf.apply_tag (tags.get ("diff-added"), s_iter, l_end);
                    int lead = 0;
                    while (lead < m.text.length && m.text[lead] == ' ') {
                        lead++;
                    }
                    if (m.text_chars > lead) {
                        Gtk.TextIter t_start;
                        buf.get_iter_at_offset (out t_start, m.line_start + m.prefix_chars + lead);
                        buf.apply_tag (tags.get ("diff-added-inline"), t_start, l_end);
                    }
                } else if (m.kind == "modified") {
                    buf.apply_tag (tags.get ("diff-modified"), s_iter, l_end);
                    if (m.peer_text != "") {
                        apply_inline_diff_tags (
                            buf,
                            tags.get ("diff-modified-inline"),
                            m.line_start + m.prefix_chars,
                            m.text,
                            m.peer_text
                        );
                    }
                } else if (m.kind == "conflict") {
                    buf.apply_tag (tags.get ("diff-conflict"), s_iter, l_end);
                } else if (m.kind == "removed") {
                    buf.apply_tag (tags.get ("diff-removed"), s_iter, l_end);
                }
            }
        }

        public static void populate_unified_diff_view (Gtk.TextView? view, string diff_text) {
            if (view == null) {
                return;
            }
            var buf = view.get_buffer ();
            var tags = ensure_diff_tags (buf);
            buf.set_text (diff_text, -1);

            int offset = 0;
            int pos = 0;
            int total_bytes = diff_text.length;
            while (pos < total_bytes) {
                int nl = diff_text.index_of_char ('\n', pos);
                int end_pos = (nl >= 0) ? nl + 1 : total_bytes;
                string line = diff_text.substring (pos, end_pos - pos);
                string trimmed = line.has_suffix ("\n") ? line.substring (0, line.length - 1) : line;
                int line_chars = line.char_count ();
                int trimmed_chars = trimmed.char_count ();

                Gtk.TextIter s_iter;
                Gtk.TextIter e_iter;
                buf.get_iter_at_offset (out s_iter, offset);
                buf.get_iter_at_offset (out e_iter, offset + trimmed_chars);

                if (line.has_prefix ("@@") || line.has_prefix ("---") || line.has_prefix ("+++")) {
                    buf.apply_tag (tags.get ("diff-hunk"), s_iter, e_iter);
                } else if (line.has_prefix ("+")) {
                    buf.apply_tag (tags.get ("diff-added"), s_iter, e_iter);
                } else if (line.has_prefix ("-")) {
                    buf.apply_tag (tags.get ("diff-removed"), s_iter, e_iter);
                }
                offset += line_chars;
                pos = end_pos;
            }
        }

        private class BlameSpan {
            public int line_start;
            public int meta_chars;
            public int ln_chars;
            public int code_chars;
            public BlameLine entry;

            public BlameSpan (
                int line_start,
                int meta_chars,
                int ln_chars,
                int code_chars,
                BlameLine entry
            ) {
                this.line_start = line_start;
                this.meta_chars = meta_chars;
                this.ln_chars = ln_chars;
                this.code_chars = code_chars;
                this.entry = entry;
            }
        }

        /** Commit header from plain values (avatar initials, "Commit id", "by author · date", parents, message). */
        public static void populate_commit_header_values (
            Gtk.Box? box,
            string initials,
            string title,
            string byline,
            string parents_text,
            string message
        ) {
            if (box == null) {
                return;
            }
            clear_box (box);
            var top_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            var avatar = make_label (initials, "sg-avatar", 0.5f);
            avatar.set_size_request (40, 40);
            avatar.set_valign (Gtk.Align.START);
            avatar.set_halign (Gtk.Align.CENTER);
            top_row.append (avatar);
            var meta_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            meta_col.append (make_label (title));
            meta_col.append (make_label (byline, "sg-secondary"));
            meta_col.append (make_label (parents_text, "sg-muted"));
            top_row.append (meta_col);
            box.append (top_row);
            var msg = make_label (message, null, 0.0f, false, null, true);
            msg.set_selectable (true);
            box.append (msg);
        }

        public static void populate_agent_sessions_list (
            Gtk.ListBox? listbox,
            Gee.List<AgentSession> sessions
        ) {
            if (listbox == null) {
                return;
            }
            disable_horizontal_scroll (listbox);
            clear_listbox (listbox);

            for (int idx = 0; idx < sessions.size; idx++) {
                var session = sessions.get (idx);
                var row = new Gtk.ListBoxRow ();
                if (idx % 2 == 1) {
                    row.add_css_class ("sg-row-alt");
                }
                var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 3);
                var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                top.append (make_label (session.title, null, 0.0f, true, Pango.EllipsizeMode.END));

                string raw_status = session.status;
                string status = (raw_status.length > 0)
                    ? raw_status.substring (0, 1).ascii_up () + raw_status.substring (1).ascii_down ()
                    : "Read";
                string status_css = "sg-pill-remote";
                string status_label = status;
                if (status == "Running") {
                    status_css = "sg-badge-pass";
                    status_label = _("Running");
                } else if (status == "Unread") {
                    status_css = "sg-badge-ahead";
                    status_label = _("Unread");
                } else if (status == "Read") {
                    status_label = _("Read");
                } else if (status == "Done") {
                    status_label = _("Done");
                } else if (status == "Draft") {
                    status_label = _("Draft");
                } else if (status == "Paused") {
                    status_label = _("Paused");
                }
                top.append (make_pill (status_label, status_css));
                col.append (top);

                string sub = "%s · %s · %s".printf (session.provider, session.branch, session.model);
                var sub_lbl = make_label (
                    sub,
                    (idx > 0) ? "sg-muted" : "sg-secondary",
                    0.0f,
                    false,
                    Pango.EllipsizeMode.END
                );
                sub_lbl.set_max_width_chars (34);
                col.append (sub_lbl);

                row.set_child (col);
                listbox.append (row);
            }
            select_row (listbox, 0);
        }

        private static Gsk.RenderNode? pump_layout_and_snapshot (
            Gtk.Widget widget,
            Gtk.WidgetPaintable paintable,
            out int width,
            out int height,
            double timeout_s = 2.0
        ) {
            var ctx = GLib.MainContext.default ();
            // Let asynchronous view-model work (e.g. lazily loaded rows) finish before the window
            // is shown, so its first layout already has the final content. Waiting for extra
            // frames after showing it instead makes renders depend on when the compositor focuses
            // the window (focus outlines appear at an unpredictable moment).
            var nogit_view = widget.get_data<View> ("nogit-view");
            int64 load_deadline = GLib.get_monotonic_time () + 2000000;
            while (GLib.get_monotonic_time () < load_deadline) {
                while (ctx.pending ()) {
                    ctx.iteration (false);
                }
                if (nogit_view == null || !nogit_view.is_loading) {
                    break;
                }
                Thread.usleep (5000);
            }
            int target_w = 0;
            var win = widget as Gtk.Window;
            if (win != null) {
                int default_w;
                int default_h;
                win.get_default_size (out default_w, out default_h);
                target_w = int.max (0, default_w);
                if (!win.get_mapped ()) {
                    win.present ();
                }
            } else {
                var root = widget.get_root () as Gtk.Window;
                if (root != null && !root.get_mapped ()) {
                    root.present ();
                }
            }

            Gsk.RenderNode? node = null;
            width = 1;
            height = 1;
            int64 deadline = GLib.get_monotonic_time () + (int64) (timeout_s * 1000000.0);
            while (GLib.get_monotonic_time () < deadline) {
                while (ctx.pending ()) {
                    ctx.iteration (false);
                }
                if (widget.get_mapped () && widget.get_width () > 0 && widget.get_height () > 0) {
                    if (target_w == 0 || widget.get_width () >= target_w) {
                        width = widget.get_width ();
                        height = widget.get_height ();
                        var snapshot = new Gtk.Snapshot ();
                        paintable.snapshot (snapshot, (double) width, (double) height);
                        node = snapshot.to_node ();
                        if (node != null) {
                            for (int i = 0; i < 4; i++) {
                                ctx.iteration (false);
                            }
                            var snapshot2 = new Gtk.Snapshot ();
                            paintable.snapshot (snapshot2, (double) width, (double) height);
                            var settled = snapshot2.to_node ();
                            if (settled != null) {
                                node = settled;
                            }
                            break;
                        }
                    }
                }
                Thread.usleep (10000);
            }
            return node;
        }

        public static string render_widget_to_png (Gtk.Widget widget, string out_path) throws GLib.Error {
            string? parent_dir = Path.get_dirname (out_path);
            if (parent_dir != null && parent_dir != "" && parent_dir != ".") {
                DirUtils.create_with_parents (parent_dir, 0755);
            }

            var paintable = new Gtk.WidgetPaintable (widget);
            int width;
            int height;
            Gsk.RenderNode? node = pump_layout_and_snapshot (widget, paintable, out width, out height);

            if (node == null) {
                width = int.max (1, widget.get_width ());
                height = int.max (1, widget.get_height ());
                var rgba = Gdk.RGBA ();
                rgba.parse (pal ("bg_app", "#1e1e21"));
                Graphene.Rect color_bounds = Graphene.Rect ();
                color_bounds.init (0.0f, 0.0f, (float) width, (float) height);
                node = new Gsk.ColorNode (rgba, color_bounds);
            }

            Graphene.Rect bounds = Graphene.Rect ();
            bounds.init (0.0f, 0.0f, (float) width, (float) height);

            var renderer = new Gsk.CairoRenderer ();
            Gdk.Texture? texture = null;
            try {
                if (renderer.realize (null)) {
                    texture = renderer.render_texture (node, bounds);
                }
            } finally {
                renderer.unrealize ();
            }

            if (texture == null) {
                var native = widget.get_native ();
                var native_renderer = (native != null) ? native.get_renderer () : null;
                if (native_renderer != null) {
                    texture = native_renderer.render_texture (node, bounds);
                }
            }

            if (texture == null) {
                throw new GLib.IOError.FAILED ("Unable to render widget snapshot to texture for %s", out_path);
            }

            texture.save_to_png (out_path);
            return out_path;
        }
    }
}
