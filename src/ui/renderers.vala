using NoGit.ViewModels;
using NoGit.Git;

namespace NoGit.UI {

    /** Where draw_graph_rows painted one ref pill: graph row, pill index, and its x span. */
    public class GraphPillHit : GLib.Object {
        public int row { get; construct; }
        public int index { get; construct; }
        public double x0 { get; construct; }
        public double x1 { get; construct; }

        public GraphPillHit (int row, int index, double x0, double x1) {
            Object (row: row, index: index, x0: x0, x1: x1);
        }
    }

    public class Renderers : GLib.Object {

        public const string[] GRAPH_LANE_COLORS = {
            "#D98245",
            "#4FA4D8",
            "#5CB874",
            "#C86D9E",
            "#B9A64C",
            "#67B7B1",
            "#9E7AD6",
            "#D46666",
            "#8BC34A",
            "#4DB6AC",
            "#7986CB",
            "#FFB74D",
            "#BA68C8",
            "#4FC3F7",
            "#AED581",
            "#E57373"
        };

        private class PillToken {
            public bool is_triangle { get; private set; }
            public string text { get; private set; }
            public double width { get; private set; }
            public Pango.Layout? layout { get; private set; }

            public PillToken.text_token (string text, double width, Pango.Layout layout) {
                this.is_triangle = false;
                this.text = text;
                this.width = width;
                this.layout = layout;
            }

            public PillToken.tri_token (double width) {
                this.is_triangle = true;
                this.text = "";
                this.width = width;
                this.layout = null;
            }
        }

        private class RowLane {
            public int row { get; private set; }
            public int lane { get; private set; }

            public RowLane (int row, int lane) {
                this.row = row;
                this.lane = lane;
            }
        }

        private static Gee.HashMap<string, string>? _palette = null;

        private static Gee.HashMap<string, string> palette () {
            if (_palette == null) {
                _palette = Theme.load_palette ();
            }
            return _palette;
        }

        private static string pal (string key, string fallback = "#e0e0e0") {
            var map = palette ();
            if (map.has_key (key)) {
                return map.get (key);
            }
            return fallback;
        }

        private static void parse_hex_rgba (
            string hex_color,
            double alpha,
            out double r,
            out double g,
            out double b,
            out double a
        ) {
            string clean = hex_color.has_prefix ("#") ? hex_color.substring (1) : hex_color;
            if (clean.length != 6) {
                r = 0.88;
                g = 0.88;
                b = 0.88;
                a = alpha;
                return;
            }
            uint64 rv = 0;
            uint64 gv = 0;
            uint64 bv = 0;
            if (!uint64.try_parse (clean.substring (0, 2), out rv, null, 16) ||
                !uint64.try_parse (clean.substring (2, 2), out gv, null, 16) ||
                !uint64.try_parse (clean.substring (4, 2), out bv, null, 16)) {
                r = 0.88;
                g = 0.88;
                b = 0.88;
                a = alpha;
                return;
            }
            r = (double) rv / 255.0;
            g = (double) gv / 255.0;
            b = (double) bv / 255.0;
            a = alpha;
        }

        private static void set_color (Cairo.Context cr, string hex_color, double alpha = 1.0) {
            double r, g, b, a;
            parse_hex_rgba (hex_color, alpha, out r, out g, out b, out a);
            cr.set_source_rgba (r, g, b, a);
        }

        private static bool prepare_context (Cairo.Context? cr, int width, int height) {
            if (cr == null || width <= 0 || height <= 0) {
                return false;
            }
            cr.save ();
            cr.set_antialias (Cairo.Antialias.BEST);
            cr.rectangle (0.0, 0.0, (double) width, (double) height);
            cr.clip ();
            return true;
        }

        private static void rounded_rect (
            Cairo.Context cr,
            double x,
            double y,
            double w,
            double h,
            double radius
        ) {
            double r = double.max (0.0, double.min (radius, double.min (w * 0.5, h * 0.5)));
            cr.new_sub_path ();
            cr.arc (x + w - r, y + r, r, -Math.PI * 0.5, 0.0);
            cr.arc (x + w - r, y + h - r, r, 0.0, Math.PI * 0.5);
            cr.arc (x + r, y + h - r, r, Math.PI * 0.5, Math.PI);
            cr.arc (x + r, y + r, r, Math.PI, Math.PI * 1.5);
            cr.close_path ();
        }

        /**
         * Scale of the canvas UI text (graph rows, ref pills, journal) against the sizes written
         * below, kept equal to the stylesheet's (its sizes are 1.25 × the original 12px base).
         * Monospace glyphs (conflict markers) keep their size.
         */
        public const double TEXT_SCALE = 1.25;
        /** Height of a ref pill; its text is 10px × TEXT_SCALE. */
        public const double PILL_HEIGHT = 20.0;
        /** Side of the author-initials badge at a graph row's right edge. */
        private const double BADGE_SIZE = 22.0;

        /* Interface / code fonts from the font preferences (see Theme.apply_fonts). Static field
         * initializers only run once the class is initialized, so null / 0 mean "built-in". */
        private static string? ui_font_family;
        private static double ui_font_scale;
        private static string? code_font_family;

        /**
         * Sets the canvas fonts. Canvas rows have a fixed height, so the interface size only
         * scales canvas text between 0.8× and 1.25×; monospace glyphs keep their size.
         */
        public static void set_fonts (string ui_family, double ui_scale, string code_family) {
            ui_font_family = ui_family;
            ui_font_scale = ui_scale.clamp (0.8, 1.25);
            code_font_family = code_family;
        }

        /* `family` is "Noto Sans" (interface text) or "JetBrains Mono" (monospace glyphs); either
         * is mapped to the font chosen in Preferences. */
        private static Pango.Layout create_pango_layout (
            Cairo.Context cr,
            string text,
            string family,
            double size_px,
            bool bold
        ) {
            var layout = Pango.cairo_create_layout (cr);
            var desc = new Pango.FontDescription ();
            bool ui_text = family == "Noto Sans";
            desc.set_family (ui_text ? (ui_font_family ?? family) : (code_font_family ?? family));
            desc.set_weight (bold ? Pango.Weight.BOLD : Pango.Weight.NORMAL);
            double scale = ui_text ? TEXT_SCALE * (ui_font_scale > 0.0 ? ui_font_scale : 1.0) : 1.0;
            desc.set_absolute_size (size_px * scale * Pango.SCALE);
            layout.set_font_description (desc);
            layout.set_text (text, -1);
            return layout;
        }

        private static void measure_layout (Pango.Layout layout, out double w, out double h) {
            int pw, ph;
            layout.get_size (out pw, out ph);
            w = (double) pw / (double) Pango.SCALE;
            h = (double) ph / (double) Pango.SCALE;
        }

        private static void draw_layout_centered_y (
            Cairo.Context cr,
            Pango.Layout layout,
            double x,
            double cy
        ) {
            double w, h;
            measure_layout (layout, out w, out h);
            cr.move_to (x, cy - h * 0.5);
            Pango.cairo_show_layout (cr, layout);
        }

        private static string utf8_chop_last (string s) {
            int count = s.char_count ();
            if (count <= 1) {
                return "";
            }
            int byte_idx = s.index_of_nth_char (count - 1);
            return s.substring (0, byte_idx);
        }

        private static Gee.ArrayList<PillToken> measure_pill_parts (
            Cairo.Context cr,
            string label,
            double font_size,
            bool bold,
            out double total_w
        ) {
            string[] parts = label.split ("▶");
            var tokens = new Gee.ArrayList<PillToken> ();
            total_w = 0.0;
            for (int idx = 0; idx < parts.length; idx++) {
                string part = parts[idx];
                if (part.length > 0) {
                    var layout = create_pango_layout (cr, part, "Noto Sans", font_size, bold);
                    double w, h;
                    measure_layout (layout, out w, out h);
                    tokens.add (new PillToken.text_token (part, w, layout));
                    total_w += w;
                }
                if (idx < parts.length - 1) {
                    double tri_w = 6.5;
                    tokens.add (new PillToken.tri_token (tri_w));
                    total_w += tri_w;
                }
            }
            return tokens;
        }

        private static string fit_pill_label (
            Cairo.Context cr,
            string label,
            double max_width,
            double font_size,
            bool bold
        ) {
            if (label.length == 0 || max_width <= 12.0) {
                return "";
            }
            double total_w;
            measure_pill_parts (cr, label, font_size, bold, out total_w);
            if (total_w <= max_width) {
                return label;
            }
            string ellipsis = "…";
            string trimmed = label;
            while (trimmed.char_count () > 1) {
                double cur_w;
                measure_pill_parts (cr, trimmed + ellipsis, font_size, bold, out cur_w);
                if (cur_w <= max_width) {
                    return trimmed + ellipsis;
                }
                trimmed = utf8_chop_last (trimmed);
            }
            return "";
        }

        /** Room a pill's worktree mark takes before its text. */
        private const double PILL_MARK_W = 14.0;

        /* A worktree's palette color ("teal") as hex. */
        private static string worktree_hex (string color) {
            switch (color) {
                case "teal": return pal ("wt_teal", "#3fb8a8");
                case "orange": return pal ("wt_orange", "#e07b39");
                case "purple": return pal ("wt_purple", "#a07be0");
                case "yellow": return pal ("wt_yellow", "#d9b44a");
                case "pink": return pal ("wt_pink", "#e06fa8");
                case "green": return pal ("wt_green", "#4ea854");
                case "red": return pal ("wt_red", "#d94a38");
                default: return pal ("wt_blue", "#5b9cf0");
            }
        }

        /*
         * A pill's worktree mark at (x, cy): a dot for this worktree's checked-out branch, a small
         * folder for a branch open in another worktree.
         */
        private static void draw_pill_mark (Cairo.Context cr, double x, double cy, string color, bool dot) {
            set_color (cr, worktree_hex (color));
            if (dot) {
                cr.arc (x + 4.0, cy, 3.6, 0.0, 2.0 * Math.PI);
                cr.fill ();
                return;
            }
            rounded_rect (cr, x, cy - 4.5, 4.5, 3.0, 0.8);
            cr.fill ();
            rounded_rect (cr, x, cy - 3.0, 10.0, 7.5, 1.2);
            cr.fill ();
        }

        private static double draw_pill (
            Cairo.Context cr,
            double x,
            double y,
            string label,
            string bg_hex,
            string border_hex,
            string text_hex,
            double font_size = 10.0,
            bool bold = false,
            string mark_color = "",
            bool mark_dot = false
        ) {
            double text_w;
            var tokens = measure_pill_parts (cr, label, font_size, bold, out text_w);
            double pad_x = 6.0;
            double mark_w = mark_color != "" ? PILL_MARK_W : 0.0;
            double pill_w = text_w + pad_x * 2.0 + mark_w;
            double pill_h = PILL_HEIGHT;
            rounded_rect (cr, x, y, pill_w, pill_h, 3.0);
            set_color (cr, bg_hex);
            cr.fill_preserve ();
            set_color (cr, border_hex);
            cr.set_line_width (1.0);
            cr.stroke ();

            double tri_cy = y + pill_h * 0.5;
            if (mark_color != "") {
                draw_pill_mark (cr, x + pad_x, tri_cy, mark_color, mark_dot);
            }
            set_color (cr, text_hex);
            double cursor = x + pad_x + mark_w;
            foreach (var tok in tokens) {
                if (!tok.is_triangle && tok.layout != null) {
                    draw_layout_centered_y (cr, tok.layout, cursor, tri_cy);
                } else {
                    cr.move_to (cursor + 0.5, tri_cy - 3.2);
                    cr.line_to (cursor + 5.3, tri_cy);
                    cr.line_to (cursor + 0.5, tri_cy + 3.2);
                    cr.close_path ();
                    cr.fill ();
                }
                cursor += tok.width;
            }
            return pill_w;
        }

        private static void ref_style (
            string kind,
            out string bg_hex,
            out string border_hex,
            out string fg_hex,
            out bool is_bold
        ) {
            if (kind == "head") {
                bg_hex = pal ("ref_head", "#b95835");
                border_hex = "#d1704d";
                fg_hex = "#ffffff";
                is_bold = true;
                return;
            }
            if (kind == "local") {
                bg_hex = pal ("ref_local", "#3b4b6b");
                border_hex = "#536994";
                fg_hex = pal ("text_primary", "#e0e0e0");
                is_bold = true;
                return;
            }
            if (kind == "tag") {
                bg_hex = pal ("ref_tag", "#3a382c");
                border_hex = "#6b664b";
                fg_hex = "#e6dba8";
                is_bold = false;
                return;
            }
            bg_hex = pal ("ref_remote", "#2b2b30");
            border_hex = pal ("border_control", "#515259");
            fg_hex = pal ("text_secondary", "#cfcfcf");
            is_bold = false;
        }

        private static void draw_head_ring_and_triangle (
            Cairo.Context cr,
            double cx,
            double cy
        ) {
            set_color (cr, pal ("text_primary", "#e0e0e0"));
            cr.set_line_width (1.6);
            cr.arc (cx, cy, 6.8, 0.0, 2.0 * Math.PI);
            cr.stroke ();

            double tx = cx + 8.5;
            cr.move_to (tx, cy - 3.6);
            cr.line_to (tx + 4.8, cy);
            cr.line_to (tx, cy + 3.6);
            cr.close_path ();
            set_color (cr, pal ("text_primary", "#e0e0e0"));
            cr.fill ();
        }

        private static string row_bg_color (bool selected, int idx) {
            if (selected) {
                return pal ("bg_selection", "#434e90");
            }
            if (idx % 2 == 1) {
                return pal ("bg_row_alt", "#212124");
            }
            return pal ("bg_app", "#1e1e21");
        }

        private static void draw_row_band (
            Cairo.Context cr,
            int idx,
            bool selected,
            double width,
            double row_h
        ) {
            double ry = idx * row_h;
            string bg_hex = row_bg_color (selected, idx);
            if (bg_hex != pal ("bg_app", "#1e1e21")) {
                set_color (cr, bg_hex);
                cr.rectangle (0.0, ry, width, row_h);
                cr.fill ();
            }
            set_color (cr, pal ("border_subtle", "#353535"), 0.35);
            cr.set_line_width (1.0);
            cr.move_to (0.0, ry + row_h - 0.5);
            cr.line_to (width, ry + row_h - 0.5);
            cr.stroke ();
        }

        private static void draw_commit_node (
            Cairo.Context cr,
            double cx,
            double cy,
            string color_hex,
            bool is_head,
            bool is_merge,
            string bg_hex,
            bool dimmed = false
        ) {
            double radius = is_head ? 4.6 : 4.2;
            set_color (cr, bg_hex);
            cr.arc (cx, cy, radius + 1.8, 0.0, 2.0 * Math.PI);
            cr.fill ();

            set_color (cr, is_head ? pal ("ref_head", "#b95835") : color_hex, dimmed ? 0.42 : 1.0);
            cr.arc (cx, cy, radius, 0.0, 2.0 * Math.PI);
            cr.fill ();

            if (is_merge) {
                set_color (cr, bg_hex);
                cr.arc (cx, cy, 1.9, 0.0, 2.0 * Math.PI);
                cr.fill ();
            }

            if (is_head) {
                draw_head_ring_and_triangle (cr, cx, cy);
            }
        }

        private static void draw_graph_edge (
            Cairo.Context cr,
            double x0,
            double y0,
            double x1,
            double y1,
            double row_h,
            string color_hex,
            bool is_merge_branch
        ) {
            set_color (cr, color_hex);
            cr.set_line_width (1.9);
            cr.set_line_cap (Cairo.LineCap.ROUND);

            if (Math.fabs (x1 - x0) < 0.5) {
                cr.move_to (x0, y0);
                cr.line_to (x1, y1);
                cr.stroke ();
                return;
            }

            if (is_merge_branch) {
                double curve_y1 = double.min (y1, y0 + row_h);
                double mid_y = (y0 + curve_y1) * 0.5;
                cr.move_to (x0, y0);
                cr.curve_to (x0, mid_y, x1, mid_y, x1, curve_y1);
                if (curve_y1 < y1) {
                    cr.line_to (x1, y1);
                }
                cr.stroke ();
                return;
            }

            double curve_y0 = double.max (y0, y1 - row_h);
            cr.move_to (x0, y0);
            if (curve_y0 > y0) {
                cr.line_to (x0, curve_y0);
            }
            double mid_y = (curve_y0 + y1) * 0.5;
            cr.curve_to (x0, mid_y, x1, mid_y, x1, y1);
            cr.stroke ();
        }

        private static void draw_row_refs_and_subject (
            Cairo.Context cr,
            double cursor_x,
            double cy,
            double max_right,
            Gee.List<RefPillSpec> refs,
            string subject,
            bool is_head,
            bool is_selected
        ) {
            var labels = new string[refs.size];
            var kinds = new string[refs.size];
            var colors = new string[refs.size];
            for (int i = 0; i < refs.size; i++) {
                labels[i] = refs.get (i).label;
                kinds[i] = refs.get (i).kind;
                colors[i] = refs.get (i).color;
            }
            draw_row_pills_and_subject (cr, cursor_x, cy, max_right, labels, kinds, subject, is_head, is_selected,
                                        false, null, -1, colors);
        }

        private static void draw_row_pills_and_subject (
            Cairo.Context cr,
            double cursor_x,
            double cy,
            double max_right,
            string[] labels,
            string[] kinds,
            string subject,
            bool is_head,
            bool is_selected,
            bool dimmed = false,
            Gee.List<GraphPillHit>? hits = null,
            int row = -1,
            string[]? colors = null
        ) {
            double cur_x = cursor_x;
            double pill_cap = (max_right - cur_x > 420.0) ? 265.0 : 170.0;
            for (int pi = 0; pi < labels.length; pi++) {
                unowned string label = labels[pi];
                if (label.length == 0 || cur_x + 36.0 >= max_right) {
                    break;
                }
                string bg, border, fg;
                bool is_bold;
                ref_style (kinds[pi], out bg, out border, out fg, out is_bold);
                string mark = (colors != null && pi < colors.length) ? colors[pi] : "";
                double mark_w = mark != "" ? PILL_MARK_W : 0.0;
                string short_label = fit_pill_label (
                    cr,
                    label,
                    double.min (pill_cap, max_right - cur_x - 16.0) - mark_w,
                    10.0,
                    is_bold
                );
                if (short_label.length == 0) {
                    break;
                }
                double pill_w = draw_pill (cr, cur_x, cy - PILL_HEIGHT * 0.5, short_label, bg, border, fg, 10.0, is_bold,
                                           mark, kinds[pi] == "head");
                if (hits != null) {
                    hits.add (new GraphPillHit (row, pi, cur_x, cur_x + pill_w));
                }
                cur_x += pill_w + 5.0;
            }

            double avail_subject = max_right - cur_x;
            if (subject.length > 0 && avail_subject > 18.0) {
                var layout = create_pango_layout (cr, subject, "Noto Sans", 11.5, is_head);
                layout.set_width ((int) (avail_subject * Pango.SCALE));
                layout.set_height (-1);
                layout.set_ellipsize (Pango.EllipsizeMode.END);
                set_color (cr, is_selected ? "#ffffff" : pal ("text_primary", "#e0e0e0"), dimmed ? 0.45 : 1.0);
                draw_layout_centered_y (cr, layout, cur_x, cy);
            }
        }

        private static double draw_right_metadata (
            Cairo.Context cr,
            double width,
            double cy,
            double cursor_x,
            string timestamp,
            string initials,
            string? ci_status,
            bool show_initials_box = true,
            bool show_ci_pill = true,
            double min_content_gap = 60.0
        ) {
            double right_reserve = 12.0;
            if (width < 300.0) {
                return right_reserve;
            }

            if (timestamp.length > 0) {
                var ts_layout = create_pango_layout (cr, timestamp, "Noto Sans", 10.5, false);
                double ts_w, ts_h;
                measure_layout (ts_layout, out ts_w, out ts_h);
                double tx = width - right_reserve - ts_w;
                if (tx <= cursor_x + min_content_gap) {
                    return right_reserve;
                }
                set_color (cr, pal ("text_muted", "#a0a0a0"));
                draw_layout_centered_y (cr, ts_layout, tx, cy);
                right_reserve += ts_w + 10.0;
            }

            if (initials.length > 0) {
                if (show_initials_box) {
                    double badge_w = BADGE_SIZE;
                    double bx = width - right_reserve - badge_w;
                    if (bx <= cursor_x + min_content_gap) {
                        return right_reserve;
                    }
                    double by = cy - badge_w * 0.5;
                    rounded_rect (cr, bx, by, badge_w, badge_w, 3.0);
                    set_color (cr, pal ("ref_local", "#3b4b6b"));
                    cr.fill_preserve ();
                    set_color (cr, pal ("border_control", "#515259"));
                    cr.set_line_width (1.0);
                    cr.stroke ();

                    var init_layout = create_pango_layout (cr, initials, "Noto Sans", 9.5, true);
                    double iw, ih;
                    measure_layout (init_layout, out iw, out ih);
                    set_color (cr, "#ffffff");
                    draw_layout_centered_y (cr, init_layout, bx + (badge_w - iw) * 0.5, cy);
                    right_reserve += badge_w + 8.0;
                } else {
                    var init_layout = create_pango_layout (cr, initials, "Noto Sans", 10.0, true);
                    double init_w, init_h;
                    measure_layout (init_layout, out init_w, out init_h);
                    double ix = width - right_reserve - init_w;
                    if (ix <= cursor_x + min_content_gap) {
                        return right_reserve;
                    }
                    set_color (cr, pal ("text_secondary", "#cfcfcf"));
                    draw_layout_centered_y (cr, init_layout, ix, cy);
                    right_reserve += init_w + 10.0;
                }
            }

            if (show_ci_pill && ci_status != null && ci_status.length > 0) {
                double text_w;
                measure_pill_parts (cr, ci_status, 10.0, true, out text_w);
                double ci_w = text_w + 12.0;
                double px = width - right_reserve - ci_w;
                if (px <= cursor_x + min_content_gap) {
                    return right_reserve;
                }
                string incoming = pal ("status_incoming", "#4ea854");
                double drawn_w = draw_pill (
                    cr,
                    px,
                    cy - PILL_HEIGHT * 0.5,
                    ci_status,
                    "#1f4722",
                    incoming,
                    incoming,
                    10.0,
                    true
                );
                right_reserve += drawn_w + 8.0;
            }

            return right_reserve;
        }

        public static void draw_commit_graph (
            Gtk.DrawingArea? da,
            Cairo.Context cr,
            int width,
            int height,
            Gee.List<CommitGraphRow> commits
        ) {
            if (!prepare_context (cr, width, height)) {
                return;
            }

            double w = (double) width;
            double h = (double) height;

            set_color (cr, pal ("bg_app", "#1e1e21"));
            cr.rectangle (0.0, 0.0, w, h);
            cr.fill ();

            if (commits.size == 0) {
                cr.restore ();
                return;
            }

            double row_h = GRAPH_ROW_HEIGHT;
            double lane_step = 15.0;
            double left_pad = 16.0;
            int max_lane = 0;
            foreach (var c in commits) {
                if (c.lane > max_lane) {
                    max_lane = c.lane;
                }
            }
            double graph_col_w = double.max (46.0, left_pad + (max_lane + 1) * lane_step + 14.0);
            if (width < 180) {
                graph_col_w = double.min (graph_col_w, w * 0.65);
            }

            var index_by_sha = new Gee.HashMap<string, RowLane> ();
            for (int idx = 0; idx < commits.size; idx++) {
                var c = commits.get (idx);
                index_by_sha.set (c.sha, new RowLane (idx, c.lane));
                if (idx * row_h <= h) {
                    draw_row_band (cr, idx, c.selected, w, row_h);
                }
            }

            for (int idx = 0; idx < commits.size; idx++) {
                var c = commits.get (idx);
                double x0 = left_pad + c.lane * lane_step;
                double y0 = idx * row_h + row_h * 0.5;
                for (int p_idx = 0; p_idx < c.parents.size; p_idx++) {
                    string parent_sha = c.parents.get (p_idx);
                    if (index_by_sha.has_key (parent_sha)) {
                        var target = index_by_sha.get (parent_sha);
                        double x1 = left_pad + target.lane * lane_step;
                        double y1 = target.row * row_h + row_h * 0.5;
                        bool is_merge_branch = c.parents.size >= 2 && p_idx > 0;
                        int edge_lane = is_merge_branch ? target.lane : c.lane;
                        int color_idx = (edge_lane >= 0 ? edge_lane : -edge_lane) % GRAPH_LANE_COLORS.length;
                        draw_graph_edge (
                            cr,
                            x0,
                            y0,
                            x1,
                            y1,
                            row_h,
                            GRAPH_LANE_COLORS[color_idx],
                            is_merge_branch
                        );
                    } else {
                        int color_idx = (c.lane >= 0 ? c.lane : -c.lane) % GRAPH_LANE_COLORS.length;
                        set_color (cr, GRAPH_LANE_COLORS[color_idx], 0.7);
                        cr.set_line_width (1.8);
                        cr.move_to (x0, y0);
                        cr.line_to (x0, h);
                        cr.stroke ();
                    }
                }
            }

            for (int idx = 0; idx < commits.size; idx++) {
                double ry = idx * row_h;
                if (ry > h) {
                    break;
                }
                var c = commits.get (idx);
                double cy = ry + row_h * 0.5;
                double cx = left_pad + c.lane * lane_step;
                bool is_merge = c.parents.size >= 2;
                int color_idx = (c.lane >= 0 ? c.lane : -c.lane) % GRAPH_LANE_COLORS.length;
                draw_commit_node (
                    cr,
                    cx,
                    cy,
                    GRAPH_LANE_COLORS[color_idx],
                    c.is_head,
                    is_merge,
                    row_bg_color (c.selected, idx)
                );

                if (width < 140) {
                    continue;
                }

                double cursor_x = graph_col_w + 6.0;
                double right_reserve = draw_right_metadata (
                    cr,
                    w,
                    cy,
                    cursor_x,
                    c.timestamp,
                    c.initials,
                    c.ci_status,
                    true,
                    true
                );
                double max_content_right = w - right_reserve;
                draw_row_refs_and_subject (
                    cr,
                    cursor_x,
                    cy,
                    max_content_right,
                    c.refs,
                    c.subject,
                    c.is_head,
                    c.selected
                );
            }

            cr.restore ();
        }

        /** Row height of the graph and journal canvases (fits TEXT_SCALE text and PILL_HEIGHT). */
        public const double GRAPH_ROW_HEIGHT = 30.0;

        /**
         * Left edge of a row's ref pills and subject: one lane step past the rightmost lane the row
         * touches (its node or any edge crossing it), so the text hugs the graph like SmartGit does.
         */
        private static double row_text_x (GraphRow g, double left_pad, double lane_step) {
            int max_lane = g.lane;
            foreach (var e in g.edges) {
                max_lane = int.max (max_lane, int.max (e.from_lane, e.to_lane));
            }
            return left_pad + (max_lane + 1) * lane_step + 6.0;
        }

        /**
         * Virtualised commit graph: paints only the rows visible at `scroll_y` (pixels from the
         * top of the full list), using each row's own GraphRow edges, so the cost does not depend
         * on the length of the history. Same look as draw_commit_graph (bands, lanes, nodes, ref
         * pills, subject, initials, date). While a text filter is active the lanes are hidden.
         * When `hits` is given it receives where each ref pill was painted.
         */
        public static void draw_graph_rows (
            Cairo.Context cr,
            int width,
            int height,
            GraphPanelViewModel vm,
            double scroll_y,
            Gee.List<GraphPillHit>? hits = null
        ) {
            if (!prepare_context (cr, width, height)) {
                return;
            }
            double w = (double) width;
            double h = (double) height;
            set_color (cr, pal ("bg_app", "#1e1e21"));
            cr.rectangle (0.0, 0.0, w, h);
            cr.fill ();

            int n = vm.row_count;
            if (n == 0) {
                cr.restore ();
                return;
            }
            double row_h = GRAPH_ROW_HEIGHT;
            double lane_step = 15.0;
            double left_pad = 16.0;
            bool is_reflog = (vm.reflog_ref != null && vm.reflog_ref != "");
            bool show_lanes = !vm.filter_active && !is_reflog;
            int lanes = show_lanes ? vm.max_lanes : 1;
            double graph_col_w = is_reflog
                ? 28.0
                : double.max (46.0, left_pad + lanes * lane_step + 14.0);
            graph_col_w = double.min (graph_col_w, double.max (46.0, w * 0.45));
            int first = int.max (0, (int) (scroll_y / row_h));
            int last = int.min (n - 1, (int) ((scroll_y + h) / row_h));
            int head_row = vm.head_row ();

            for (int i = first; i <= last; i++) {
                double ry = i * row_h - scroll_y;
                bool row_sel = vm.is_row_selected (i);
                string bg_hex = row_bg_color (row_sel, i);
                if (bg_hex != pal ("bg_app", "#1e1e21")) {
                    set_color (cr, bg_hex);
                    cr.rectangle (0.0, ry, w, row_h);
                    cr.fill ();
                }
                set_color (cr, pal ("border_subtle", "#353535"), 0.35);
                cr.set_line_width (1.0);
                cr.move_to (0.0, ry + row_h - 0.5);
                cr.line_to (w, ry + row_h - 0.5);
                cr.stroke ();
            }

            // Lanes and nodes, clipped to the graph column.
            cr.save ();
            cr.rectangle (0.0, 0.0, graph_col_w, h);
            cr.clip ();
            if (show_lanes) {
                int wt_row = vm.working_tree_row ();
                int wt_lane = wt_row >= 0 ? vm.working_tree_lane : -1;
                int wt_target = vm.working_tree_target_row ();
                string wt_color = pal ("status_conflict", "#d94a38");
                for (int i = first; i <= last; i++) {
                    double ry = i * row_h - scroll_y;
                    var g = vm.graph_at (i);
                    bool in_wt_span = (wt_lane >= 0 && wt_target > wt_row && i >= wt_row && i <= wt_target);
                    foreach (var e in g.edges) {
                        double x_from = left_pad + e.from_lane * lane_step;
                        double x_to = left_pad + e.to_lane * lane_step;
                        bool is_wt_edge = in_wt_span && (
                            (i == wt_row && e.kind == EdgeKind.FROM_NODE && e.from_lane == wt_lane)
                            || (i > wt_row && i < wt_target && e.kind == EdgeKind.PASS_THROUGH
                                && e.from_lane == wt_lane && e.to_lane == wt_lane)
                            || (i == wt_target && e.kind == EdgeKind.INTO_NODE && e.from_lane == wt_lane)
                        );
                        string color = is_wt_edge
                            ? wt_color
                            : GRAPH_LANE_COLORS[e.color.abs () % GRAPH_LANE_COLORS.length];
                        switch (e.kind) {
                            case EdgeKind.PASS_THROUGH:
                                draw_lane_segment (cr, x_from, ry, x_to, ry + row_h, color);
                                break;
                            case EdgeKind.INTO_NODE:
                                draw_lane_segment (cr, x_from, ry, x_to, ry + row_h * 0.5, color);
                                break;
                            case EdgeKind.FROM_NODE:
                                draw_lane_segment (cr, x_from, ry + row_h * 0.5, x_to, ry + row_h, color);
                                break;
                        }
                    }
                }
            }
            for (int i = first; i <= last; i++) {
                double cy = i * row_h - scroll_y + row_h * 0.5;
                bool row_sel = vm.is_row_selected (i);
                var g = vm.graph_at (i);
                double cx = left_pad + (show_lanes ? g.lane : 0) * lane_step;
                if (vm.is_working_tree_at (i)) {
                    draw_working_tree_node (cr, cx, cy, row_bg_color (row_sel, i));
                } else {
                    string color = GRAPH_LANE_COLORS[g.color.abs () % GRAPH_LANE_COLORS.length];
                    draw_commit_node (cr, cx, cy, color, i == head_row, g.is_merge,
                                      row_bg_color (row_sel, i), vm.is_recyclable_at (i));
                }
            }
            cr.restore ();

            if (width >= 140) {
                for (int i = first; i <= last; i++) {
                    double cy = i * row_h - scroll_y + row_h * 0.5;
                    bool row_sel = vm.is_row_selected (i);
                    if (vm.is_working_tree_at (i)) {
                        string[] no_labels = {};
                        string[] no_kinds = {};
                        double wt_text_x = show_lanes
                            ? row_text_x (vm.graph_at (i), left_pad, lane_step)
                            : graph_col_w + 6.0;
                        draw_row_pills_and_subject (
                            cr, wt_text_x, cy, w - 12.0,
                            no_labels, no_kinds,
                            vm.working_tree_label,
                            true,
                            row_sel,
                            false
                        );
                    } else {
                        var c = vm.commit_at (i);
                        if (c == null) {
                            continue;
                        }
                        // Metadata keeps the shared column so date/initials do not flicker in and out per row.
                        double cursor_x = graph_col_w + 6.0;
                        double right_reserve = draw_right_metadata (
                            cr, w, cy, cursor_x,
                            Format.relative_date (c.author.when),
                            Format.initials (c.author.name),
                            null, true, false
                        );
                        // The subject follows this row's own graph width.
                        double text_x = show_lanes ? row_text_x (vm.graph_at (i), left_pad, lane_step) : cursor_x;
                        string[] labels;
                        string[] kinds;
                        string[] colors;
                        vm.pills_with_colors_at (i, out labels, out kinds, out colors);
                        draw_row_pills_and_subject (cr, text_x, cy, w - right_reserve, labels, kinds,
                                                    vm.row_display_subject (i), i == head_row, row_sel, vm.is_recyclable_at (i),
                                                    hits, i, colors);
                    }
                }
            }
            cr.restore ();
        }

        private static void draw_working_tree_node (
            Cairo.Context cr,
            double cx,
            double cy,
            string bg_hex
        ) {
            double radius = 4.4;
            set_color (cr, bg_hex);
            cr.arc (cx, cy, radius + 1.4, 0.0, 2.0 * Math.PI);
            cr.fill ();

            set_color (cr, pal ("status_conflict", "#d94a38"));
            cr.set_line_width (1.8);
            cr.arc (cx, cy, radius, 0.0, 2.0 * Math.PI);
            cr.stroke ();
        }

        /* One lane piece within a row: straight when the lane does not change, else an S-curve. */
        private static void draw_lane_segment (Cairo.Context cr, double x0, double y0, double x1, double y1, string color_hex) {
            set_color (cr, color_hex);
            cr.set_line_width (1.9);
            cr.set_line_cap (Cairo.LineCap.ROUND);
            cr.move_to (x0, y0);
            if (Math.fabs (x1 - x0) < 0.5) {
                cr.line_to (x1, y1);
            } else {
                double mid = (y0 + y1) * 0.5;
                cr.curve_to (x0, mid, x1, mid, x1, y1);
            }
            cr.stroke ();
        }

        private static string journal_state_color (string state) {
            if (state == "ahead") {
                return pal ("status_ahead", "#e07b39");
            }
            if (state == "incoming") {
                return pal ("status_incoming", "#4ea854");
            }
            return pal ("graph_common", "#7a7a82");
        }

        private static double row_center_y (int row_idx, double row_h) {
            return row_idx * row_h + row_h * 0.5;
        }

        public static void draw_journal_graph (
            Gtk.DrawingArea? da,
            Cairo.Context cr,
            int width,
            int height,
            Gee.List<JournalGraphRow> commits
        ) {
            if (!prepare_context (cr, width, height)) {
                return;
            }

            double w = (double) width;
            double h = (double) height;

            set_color (cr, pal ("bg_app", "#1e1e21"));
            cr.rectangle (0.0, 0.0, w, h);
            cr.fill ();

            if (commits.size == 0) {
                cr.restore ();
                return;
            }

            double row_h = GRAPH_ROW_HEIGHT;
            double trunk_x = 20.0;
            double incoming_x = 38.0;

            var ahead_indices = new Gee.ArrayList<int> ();
            var incoming_indices = new Gee.ArrayList<int> ();
            var common_indices = new Gee.ArrayList<int> ();

            for (int idx = 0; idx < commits.size; idx++) {
                var c = commits.get (idx);
                if (idx * row_h <= h) {
                    draw_row_band (cr, idx, c.selected, w, row_h);
                }
                if (c.state == "ahead") {
                    ahead_indices.add (idx);
                } else if (c.state == "incoming") {
                    incoming_indices.add (idx);
                } else {
                    common_indices.add (idx);
                }
            }

            cr.set_line_width (2.0);
            cr.set_line_cap (Cairo.LineCap.ROUND);

            if (ahead_indices.size > 0) {
                int last_ahead = ahead_indices.get (ahead_indices.size - 1);
                int ahead_end = last_ahead;
                foreach (int ci in common_indices) {
                    if (ci > last_ahead) {
                        ahead_end = ci;
                        break;
                    }
                }
                if (ahead_end > ahead_indices.get (0)) {
                    set_color (cr, pal ("status_ahead", "#e07b39"));
                    cr.move_to (trunk_x, row_center_y (ahead_indices.get (0), row_h));
                    cr.line_to (trunk_x, row_center_y (ahead_end, row_h));
                    cr.stroke ();
                }
            }

            if (incoming_indices.size > 0) {
                set_color (cr, pal ("status_incoming", "#4ea854"));
                int first_in = incoming_indices.get (0);
                int last_in = incoming_indices.get (incoming_indices.size - 1);
                if (incoming_indices.size >= 2) {
                    cr.move_to (incoming_x, row_center_y (first_in, row_h));
                    cr.line_to (incoming_x, row_center_y (last_in, row_h));
                    cr.stroke ();
                }

                int merge_common = -1;
                foreach (int ci in common_indices) {
                    if (ci > last_in) {
                        merge_common = ci;
                        break;
                    }
                }
                if (merge_common < 0 && common_indices.size > 0) {
                    merge_common = common_indices.get (0);
                }
                if (merge_common >= 0) {
                    double y_in = row_center_y (last_in, row_h);
                    double y_common = row_center_y (merge_common, row_h);
                    double mid_y = (y_in + y_common) * 0.5;
                    cr.move_to (incoming_x, y_in);
                    cr.curve_to (incoming_x, mid_y, trunk_x, mid_y, trunk_x, y_common);
                    cr.stroke ();
                }
            }

            if (common_indices.size >= 2) {
                set_color (cr, pal ("graph_common", "#7a7a82"));
                cr.move_to (trunk_x, row_center_y (common_indices.get (0), row_h));
                cr.line_to (trunk_x, row_center_y (common_indices.get (common_indices.size - 1), row_h));
                cr.stroke ();
            }

            for (int idx = 0; idx < commits.size; idx++) {
                double ry = idx * row_h;
                if (ry > h) {
                    break;
                }
                var c = commits.get (idx);
                double cy = ry + row_h * 0.5;
                double cx = (c.state == "incoming") ? incoming_x : trunk_x;
                string color_hex = journal_state_color (c.state);

                set_color (cr, row_bg_color (c.selected, idx));
                cr.arc (cx, cy, 6.2, 0.0, 2.0 * Math.PI);
                cr.fill ();

                set_color (cr, color_hex);
                cr.arc (cx, cy, 4.6, 0.0, 2.0 * Math.PI);
                cr.fill ();

                if (c.is_head) {
                    draw_head_ring_and_triangle (cr, cx, cy);
                }

                if (width < 110) {
                    continue;
                }

                double cursor_x = 58.0;
                double right_reserve = draw_right_metadata (
                    cr,
                    w,
                    cy,
                    cursor_x,
                    c.timestamp,
                    c.initials,
                    null,
                    false,
                    false
                );
                double max_right = w - right_reserve;
                draw_row_refs_and_subject (
                    cr,
                    cursor_x,
                    cy,
                    max_right,
                    c.refs,
                    c.subject,
                    c.is_head,
                    c.selected
                );
            }

            cr.restore ();
        }

        /**
         * Ribbons at pixel positions (e.g. measured from two scrolled text views). Spans are
         * clipped to the drawing area; kinds: "modified", "added", "removed", "conflict".
         */
        public static void draw_ribbon_spans (
            Cairo.Context cr,
            int width,
            int height,
            double[] left_tops,
            double[] left_bottoms,
            double[] right_tops,
            double[] right_bottoms,
            string[] kinds,
            bool discard_badges = false,
            int hovered_badge = -1
        ) {
            if (!prepare_context (cr, width, height)) {
                return;
            }
            double w = (double) width;
            double h = (double) height;
            draw_gutter_background (cr, w, h);
            for (int i = 0; i < kinds.length; i++) {
                if (left_bottoms[i] < 0 && right_bottoms[i] < 0) {
                    continue;
                }
                if (left_tops[i] > h && right_tops[i] > h) {
                    continue;
                }
                string fill_hex, stroke_hex;
                ribbon_colors (kinds[i], out fill_hex, out stroke_hex);
                double lb = double.max (left_tops[i] + 2.0, left_bottoms[i]);
                double rb = double.max (right_tops[i] + 2.0, right_bottoms[i]);
                // With discard markers the band carries only them: no ">>" (stage) glyph.
                draw_ribbon_band (cr, w, left_tops[i], lb, right_tops[i], rb,
                                  fill_hex, stroke_hex, discard_badges ? null : ">>");
                if (discard_badges) {
                    double bx, by, bs;
                    bool delete_added = kinds[i] == "added";
                    ribbon_discard_badge (w, left_tops[i], lb, right_tops[i], rb, delete_added,
                                          out bx, out by, out bs);
                    draw_discard_badge (cr, bx, by, bs, delete_added, i == hovered_badge);
                }
            }
            cr.restore ();
        }

        /**
         * Where the discard marker of one ribbon band sits: "»" (roll back a changed block) at
         * the band's left end, next to the index side it takes; "×" (delete an added block) at
         * its right end, next to the working-tree lines it removes.
         */
        public static void ribbon_discard_badge (double width, double l_top, double l_bot,
                                                 double r_top, double r_bot, bool delete_added,
                                                 out double x, out double y, out double size) {
            size = 12.0;
            double pad = 3.0;
            if (delete_added) {
                x = width - size - pad;
                y = (r_top + r_bot) * 0.5 - size * 0.5;
            } else {
                x = pad;
                y = (l_top + l_bot) * 0.5 - size * 0.5;
            }
        }

        /* A plain light glyph on the band; hovering adds a faint box and brightens it. */
        private static void draw_discard_badge (Cairo.Context cr, double x, double y, double size,
                                                bool delete_added, bool hovered) {
            if (hovered) {
                double r = 3.0;
                cr.new_sub_path ();
                cr.arc (x + size - r, y + r, r, -GLib.Math.PI / 2.0, 0.0);
                cr.arc (x + size - r, y + size - r, r, 0.0, GLib.Math.PI / 2.0);
                cr.arc (x + r, y + size - r, r, GLib.Math.PI / 2.0, GLib.Math.PI);
                cr.arc (x + r, y + r, r, GLib.Math.PI, 1.5 * GLib.Math.PI);
                cr.close_path ();
                set_color (cr, "#ffffff", 0.18);
                cr.fill ();
            }
            if (hovered) {
                set_color (cr, "#ffffff", 1.0);
            } else {
                set_color (cr, pal ("text_primary", "#e0e0e0"), 0.85);
            }
            cr.set_line_width (1.3);
            double p = 3.5;
            if (delete_added) {
                // ×: delete the added lines.
                cr.move_to (x + p, y + p);
                cr.line_to (x + size - p, y + size - p);
                cr.move_to (x + size - p, y + p);
                cr.line_to (x + p, y + size - p);
            } else {
                // »: take the left (index) side back into the working tree.
                double cy = y + size * 0.5;
                double h = size * 0.5 - p + 0.5;
                foreach (double ox in new double[] { x + p - 0.5, x + size * 0.5 - 0.5 }) {
                    cr.move_to (ox, cy - h);
                    cr.line_to (ox + h, cy);
                    cr.line_to (ox, cy + h);
                }
            }
            cr.stroke ();
        }

        private static void ribbon_colors (
            string kind,
            out string fill_hex,
            out string stroke_hex
        ) {
            if (kind == "removed") {
                fill_hex = "#4d1f1a";
                stroke_hex = pal ("status_conflict", "#d94a38");
                return;
            }
            if (kind == "added") {
                fill_hex = pal ("diff_added_bg", "#364736");
                stroke_hex = pal ("diff_added_inline", "#006600");
                return;
            }
            if (kind == "conflict") {
                fill_hex = pal ("diff_conflict_bg", "#80200d");
                stroke_hex = pal ("status_conflict", "#d94a38");
                return;
            }
            fill_hex = pal ("diff_modified_bg", "#3a3428");
            stroke_hex = pal ("diff_modified_inline", "#805500");
        }

        private static double resolve_span_y (double val, double height) {
            return (val >= 0.0 && val <= 1.0) ? val * height : val;
        }

        private static void draw_ribbon_band (
            Cairo.Context cr,
            double width,
            double l_top,
            double l_bot,
            double r_top,
            double r_bot,
            string fill_hex,
            string stroke_hex,
            string? glyph
        ) {
            double c1_x = width * 0.45;
            double c2_x = width * 0.55;

            cr.move_to (0.0, l_top);
            cr.curve_to (c1_x, l_top, c2_x, r_top, width, r_top);
            cr.line_to (width, r_bot);
            cr.curve_to (c2_x, r_bot, c1_x, l_bot, 0.0, l_bot);
            cr.close_path ();

            set_color (cr, fill_hex, 0.92);
            cr.fill ();

            set_color (cr, stroke_hex, 0.95);
            cr.set_line_width (1.1);
            cr.move_to (0.0, l_top);
            cr.curve_to (c1_x, l_top, c2_x, r_top, width, r_top);
            cr.stroke ();
            cr.move_to (0.0, l_bot);
            cr.curve_to (c1_x, l_bot, c2_x, r_bot, width, r_bot);
            cr.stroke ();

            if (glyph != null && glyph.length > 0 && width >= 18.0 && double.min (l_bot - l_top, r_bot - r_top) >= 12.0) {
                double mid_y = (l_top + l_bot + r_top + r_bot) * 0.25;
                var layout = create_pango_layout (cr, glyph, "JetBrains Mono", 9.5, true);
                double gw, gh;
                measure_layout (layout, out gw, out gh);
                set_color (cr, pal ("text_primary", "#e0e0e0"), 0.85);
                draw_layout_centered_y (cr, layout, (width - gw) * 0.5, mid_y);
            }
        }

        private static void draw_gutter_background (Cairo.Context cr, double width, double height) {
            set_color (cr, pal ("bg_recessed", "#17171a"));
            cr.rectangle (0.0, 0.0, width, height);
            cr.fill ();

            set_color (cr, pal ("border_subtle", "#353535"));
            cr.set_line_width (1.0);
            cr.move_to (0.5, 0.0);
            cr.line_to (0.5, height);
            cr.move_to (width - 0.5, 0.0);
            cr.line_to (width - 0.5, height);
            cr.stroke ();
        }

        private static void render_ribbon_list (
            Cairo.Context cr,
            int width,
            int height,
            Gee.List<RibbonSpec> ribbons,
            int hovered_region = -1
        ) {
            if (!prepare_context (cr, width, height)) {
                return;
            }
            double w = (double) width;
            double h = (double) height;
            draw_gutter_background (cr, w, h);

            foreach (var item in ribbons) {
                double l_top = resolve_span_y (item.left_start, h);
                double l_bot = resolve_span_y (item.left_end, h);
                double r_top = resolve_span_y (item.right_start, h);
                double r_bot = resolve_span_y (item.right_end, h);
                string fill_hex, stroke_hex;
                ribbon_colors (item.kind, out fill_hex, out stroke_hex);
                double lb = double.max (l_top + 2.0, l_bot);
                double rb = double.max (r_top + 2.0, r_bot);
                // A band with a marker carries only the marker: no glyph.
                draw_ribbon_band (cr, w, l_top, lb, r_top, rb, fill_hex, stroke_hex,
                                  item.badge != null ? null : item.glyph);
                if (item.badge != null) {
                    double bx, by, bs;
                    ribbon_take_marker (w, h, l_top, lb, r_top, rb, item.badge_at_left, out bx, out by, out bs);
                    draw_take_marker (cr, bx, by, bs, item.badge, item.kind == "conflict",
                                      item.region_index >= 0 && item.region_index == hovered_region);
                }
            }

            cr.restore ();
        }

        public static void draw_conflict_ribbons (
            Gtk.DrawingArea? da,
            Cairo.Context cr,
            int width,
            int height,
            Gee.List<RibbonSpec> ribbons,
            int hovered_region = -1
        ) {
            render_ribbon_list (cr, width, height, ribbons, hovered_region);
        }

        /**
         * Where a Conflict Solver take marker sits: on the ribbon edge next to one pane
         * (`at_left`: the left pane), centred on that pane's block and kept inside the ribbon.
         */
        public static void ribbon_take_marker (double width, double height, double l_top, double l_bot,
                                               double r_top, double r_bot, bool at_left,
                                               out double x, out double y, out double size) {
            size = 14.0;
            double mid_y = at_left ? (l_top + l_bot) * 0.5 : (r_top + r_bot) * 0.5;
            x = at_left ? 1.0 : width - size - 1.0;
            y = (mid_y - size * 0.5).clamp (0.0, double.max (0.0, height - size));
        }

        /**
         * Conflict Solver take marker, a plain glyph: "take_right" (») and "take_left" («) apply
         * that side, "append" (+) adds it after the other side already taken, "delete" (×)
         * applies an empty side, so the merged lines go. Hovered: on a filled red (unresolved)
         * or green (resolved) chip.
         */
        private static void draw_take_marker (Cairo.Context cr, double x, double y, double size,
                                              string badge, bool unresolved, bool hovered) {
            if (hovered) {
                double r = 3.0;
                cr.new_sub_path ();
                cr.arc (x + size - r, y + r, r, -GLib.Math.PI / 2.0, 0.0);
                cr.arc (x + size - r, y + size - r, r, 0.0, GLib.Math.PI / 2.0);
                cr.arc (x + r, y + size - r, r, GLib.Math.PI / 2.0, GLib.Math.PI);
                cr.arc (x + r, y + r, r, GLib.Math.PI, 1.5 * GLib.Math.PI);
                cr.close_path ();
                set_color (cr, unresolved ? pal ("status_conflict", "#d94a38") : pal ("status_incoming", "#4ea854"), 0.95);
                cr.fill ();
            }
            string glyph;
            switch (badge) {
                case "take_left": glyph = "«"; break;
                case "append": glyph = "+"; break;
                case "delete": glyph = "×"; break;
                default: glyph = "»"; break;
            }
            var layout = create_pango_layout (cr, glyph, "JetBrains Mono", 14.0, false);
            double gw, gh;
            measure_layout (layout, out gw, out gh);
            if (hovered) {
                set_color (cr, "#ffffff", 1.0);
            } else {
                set_color (cr, pal ("text_primary", "#e0e0e0"), 0.85);
            }
            draw_layout_centered_y (cr, layout, x + (size - gw) * 0.5, y + size * 0.5);
        }

        public static void draw_overview_stripe (
            Gtk.DrawingArea? da,
            Cairo.Context cr,
            int width,
            int height,
            Gee.List<RibbonSpec> markers,
            double thumb_start = 0.14,
            double thumb_end = 0.38
        ) {
            if (!prepare_context (cr, width, height)) {
                return;
            }

            double w = (double) width;
            double h = (double) height;

            set_color (cr, pal ("bg_recessed", "#17171a"));
            cr.rectangle (0.0, 0.0, w, h);
            cr.fill ();

            set_color (cr, pal ("border_subtle", "#353535"));
            cr.set_line_width (1.0);
            cr.rectangle (0.5, 0.5, double.max (0.0, w - 1.0), double.max (0.0, h - 1.0));
            cr.stroke ();

            double inset = double.min (2.0, w * 0.15);
            double bar_w = double.max (2.0, w - inset * 2.0);

            foreach (var marker in markers) {
                double y_pos = resolve_span_y (marker.y, h);
                double band_h = double.max (3.0, resolve_span_y (marker.h, h));
                string tick_color;
                if (marker.kind == "added") {
                    tick_color = pal ("status_incoming", "#4ea854");
                } else if (marker.kind == "conflict") {
                    tick_color = pal ("status_conflict", "#d94a38");
                } else {
                    tick_color = pal ("status_ahead", "#e07b39");
                }

                set_color (cr, tick_color, 0.9);
                cr.rectangle (inset, y_pos, bar_w, band_h);
                cr.fill ();
            }

            double t_start = thumb_start.clamp (0.0, 1.0);
            double t_end = thumb_end.clamp (t_start, 1.0);
            double thumb_y = h * t_start;
            double thumb_w = double.max (0.0, w - 2.0);
            double thumb_span = double.max (18.0, h * (t_end - t_start));
            double thumb_h = double.max (0.0, double.min (h - thumb_y - 1.0, thumb_span));
            if (thumb_w >= 1.0 && thumb_h >= 1.0) {
                set_color (cr, pal ("bg_selection", "#434e90"), 0.28);
                cr.rectangle (1.0, thumb_y, thumb_w, thumb_h);
                cr.fill_preserve ();
                set_color (cr, pal ("text_primary", "#e0e0e0"), 0.4);
                cr.set_line_width (1.0);
                cr.stroke ();
            }

            cr.restore ();
        }

        public static void draw_lane_swatch (
            Cairo.Context cr,
            int width,
            int height,
            string hex_color,
            bool is_head = false
        ) {
            if (!prepare_context (cr, width, height)) {
                return;
            }

            double cx = width * 0.5;
            double cy = height * 0.5;
            double radius = double.max (3.2, double.min ((double) width, (double) height) * 0.34);
            set_color (cr, hex_color);
            cr.arc (cx, cy, radius, 0.0, 2.0 * Math.PI);
            cr.fill ();

            if (is_head) {
                cr.set_source_rgb (0.92, 0.92, 0.92);
                cr.set_line_width (1.2);
                cr.arc (cx, cy, radius + 1.4, 0.0, 2.0 * Math.PI);
                cr.stroke ();
            }

            cr.restore ();
        }
    }
}
