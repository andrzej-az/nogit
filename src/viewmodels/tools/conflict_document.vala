using NoGit.Core;
using NoGit.Git;

namespace NoGit.ViewModels {

    public enum ConflictChoice {
        UNRESOLVED,
        CURRENT,
        INCOMING,
        CURRENT_THEN_INCOMING,
        INCOMING_THEN_CURRENT,
        EDITED
    }

    public enum ConflictFileMode {
        TEXT_REGIONS,
        FILE_LEVEL,
        SUBMODULE
    }

    /**
     * Classifies a conflicted path as either inline region-editable text or file-level only
     * (binary, delete/modify, add/modify, symlink/mode mismatch, submodule, or malformed markers),
     * together with appropriate file-level action labels.
     */
    public class ConflictClassification : GLib.Object {
        public ConflictFileMode mode { get; construct; }
        public string reason { get; construct; }
        public string current_button_label { get; construct; }
        public string incoming_button_label { get; construct; }
        public ConflictResolutionKind current_resolution { get; construct; }
        public ConflictResolutionKind incoming_resolution { get; construct; }
        public bool show_delete_button { get; construct; }

        public ConflictClassification (
            ConflictFileMode mode,
            string reason,
            string current_button_label = "Use Current",
            string incoming_button_label = "Use Incoming",
            ConflictResolutionKind current_resolution = ConflictResolutionKind.USE_CURRENT,
            ConflictResolutionKind incoming_resolution = ConflictResolutionKind.USE_INCOMING,
            bool show_delete_button = false
        ) {
            Object (
                mode: mode,
                reason: reason,
                current_button_label: current_button_label,
                incoming_button_label: incoming_button_label,
                current_resolution: current_resolution,
                incoming_resolution: incoming_resolution,
                show_delete_button: show_delete_button
            );
        }

        public static ConflictClassification classify (
            ConflictEntry? entry,
            ConflictKind status_kind,
            GLib.Bytes? ours_bytes,
            GLib.Bytes? base_bytes,
            GLib.Bytes? theirs_bytes,
            GLib.Bytes? working_bytes,
            ParsedConflictFile? parsed = null
        ) {
            if (entry != null) {
                if ((entry.ours != null && entry.ours.mode == "160000")
                    || (entry.base_entry != null && entry.base_entry.mode == "160000")
                    || (entry.theirs != null && entry.theirs.mode == "160000")) {
                    return new ConflictClassification (
                        ConflictFileMode.SUBMODULE,
                        "Submodule pointer conflict — choose a target commit or pick from submodule history.",
                        "Use Current",
                        "Use Incoming",
                        ConflictResolutionKind.USE_CURRENT,
                        ConflictResolutionKind.USE_INCOMING,
                        false
                    );
                }
                if ((entry.ours != null && entry.ours.mode == "120000")
                    || (entry.base_entry != null && entry.base_entry.mode == "120000")
                    || (entry.theirs != null && entry.theirs.mode == "120000")) {
                    return new ConflictClassification (
                        ConflictFileMode.FILE_LEVEL,
                        "Symlink conflicts are resolved at the file level.",
                        "Keep Current Symlink",
                        "Take Incoming Symlink",
                        ConflictResolutionKind.USE_CURRENT,
                        ConflictResolutionKind.USE_INCOMING,
                        true
                    );
                }
                // Check differing file modes across existing stages.
                string? seen_mode = null;
                foreach (var st in new IndexStageEntry?[] { entry.base_entry, entry.ours, entry.theirs }) {
                    if (st == null) {
                        continue;
                    }
                    if (seen_mode == null) {
                        seen_mode = st.mode;
                    } else if (seen_mode != st.mode) {
                        return new ConflictClassification (
                            ConflictFileMode.FILE_LEVEL,
                            "File permissions differ across versions (mode %s vs %s).".printf (seen_mode, st.mode),
                            "Keep Current",
                            "Take Incoming",
                            ConflictResolutionKind.USE_CURRENT,
                            ConflictResolutionKind.USE_INCOMING,
                            false
                        );
                    }
                }
            }

            switch (status_kind) {
                case ConflictKind.DELETED_BY_US:
                    return new ConflictClassification (
                        ConflictFileMode.FILE_LEVEL,
                        "Deleted in Current branch, but modified in Incoming branch.",
                        "Delete",
                        "Keep (Modified by Incoming)",
                        ConflictResolutionKind.DELETE,
                        ConflictResolutionKind.USE_INCOMING,
                        false
                    );
                case ConflictKind.DELETED_BY_THEM:
                    return new ConflictClassification (
                        ConflictFileMode.FILE_LEVEL,
                        "Modified in Current branch, but deleted in Incoming branch.",
                        "Keep (Modified by Current)",
                        "Delete",
                        ConflictResolutionKind.USE_CURRENT,
                        ConflictResolutionKind.DELETE,
                        false
                    );
                case ConflictKind.ADDED_BY_US:
                    return new ConflictClassification (
                        ConflictFileMode.FILE_LEVEL,
                        "Added in Current branch only (absent from Incoming).",
                        "Keep (Added by Current)",
                        "Delete",
                        ConflictResolutionKind.USE_CURRENT,
                        ConflictResolutionKind.DELETE,
                        false
                    );
                case ConflictKind.ADDED_BY_THEM:
                    return new ConflictClassification (
                        ConflictFileMode.FILE_LEVEL,
                        "Added in Incoming branch only (absent from Current).",
                        "Delete",
                        "Keep (Added by Incoming)",
                        ConflictResolutionKind.DELETE,
                        ConflictResolutionKind.USE_INCOMING,
                        false
                    );
                case ConflictKind.BOTH_DELETED:
                    bool has_base = (entry != null && entry.base_entry != null)
                        || (base_bytes != null && base_bytes.get_size () > 0);
                    return new ConflictClassification (
                        ConflictFileMode.FILE_LEVEL,
                        "Deleted in both branches; remove the file from index or restore common base version.",
                        "Delete",
                        has_base ? "Restore from Base" : "",
                        ConflictResolutionKind.DELETE,
                        has_base ? ConflictResolutionKind.CONTENT : ConflictResolutionKind.DELETE,
                        false
                    );
                default:
                    break;
            }

            if (ConflictRegionParser.is_binary_bytes (ours_bytes)
                || ConflictRegionParser.is_binary_bytes (base_bytes)
                || ConflictRegionParser.is_binary_bytes (theirs_bytes)
                || ConflictRegionParser.is_binary_bytes (working_bytes)) {
                return new ConflictClassification (
                    ConflictFileMode.FILE_LEVEL,
                    "Binary file conflicts cannot be merged inline line-by-line.",
                    "Use Current (Binary)",
                    "Use Incoming (Binary)",
                    ConflictResolutionKind.USE_CURRENT,
                    ConflictResolutionKind.USE_INCOMING,
                    true
                );
            }

            if (parsed != null && !parsed.valid_utf8) {
                return new ConflictClassification (
                    ConflictFileMode.FILE_LEVEL,
                    "File is not UTF-8 text and cannot be edited safely inline.",
                    "Use Current",
                    "Use Incoming",
                    ConflictResolutionKind.USE_CURRENT,
                    ConflictResolutionKind.USE_INCOMING,
                    true
                );
            }

            if (parsed != null && parsed.malformed) {
                return new ConflictClassification (
                    ConflictFileMode.FILE_LEVEL,
                    parsed.malformed_reason ?? "Conflict markers in working file are malformed.",
                    "Use Current",
                    "Use Incoming",
                    ConflictResolutionKind.USE_CURRENT,
                    ConflictResolutionKind.USE_INCOMING,
                    true
                );
            }

            return new ConflictClassification (
                ConflictFileMode.TEXT_REGIONS,
                "Three-way text conflict"
            );
        }
    }

    /** Per-region mutable resolution state inside {@link ConflictDocument}. */
    public class ConflictRegionState : GLib.Object {
        public int index { get; construct; }
        public ConflictSegment segment { get; construct; }
        public ConflictChoice choice { get; set; default = ConflictChoice.UNRESOLVED; }
        public Gee.ArrayList<string>? edited_lines { get; set; default = null; }
        public Gee.ArrayList<string>? aligned_base_lines { get; set; default = null; }
        /**
         * Not a conflict: a block git merged on its own, where Current and/or Incoming differ
         * from the merged text. Starts resolved with whichever side (or mix) git kept.
         */
        public bool auto_merged { get; set; default = false; }

        public bool is_resolved {
            get { return choice != ConflictChoice.UNRESOLVED; }
        }

        public ConflictRegionState (int index, ConflictSegment segment) {
            Object (index: index, segment: segment);
            if (segment.base_lines != null) {
                var copy = new Gee.ArrayList<string> ();
                copy.add_all (segment.base_lines);
                aligned_base_lines = copy;
            }
        }

        public Gee.ArrayList<string> effective_lines (int marker_size) {
            var out_lines = new Gee.ArrayList<string> ();
            switch (choice) {
                case ConflictChoice.CURRENT:
                    out_lines.add_all (segment.current_lines);
                    break;
                case ConflictChoice.INCOMING:
                    out_lines.add_all (segment.incoming_lines);
                    break;
                case ConflictChoice.CURRENT_THEN_INCOMING:
                    out_lines.add_all (segment.current_lines);
                    out_lines.add_all (segment.incoming_lines);
                    break;
                case ConflictChoice.INCOMING_THEN_CURRENT:
                    out_lines.add_all (segment.incoming_lines);
                    out_lines.add_all (segment.current_lines);
                    break;
                case ConflictChoice.EDITED:
                    if (edited_lines != null) {
                        out_lines.add_all (edited_lines);
                    }
                    break;
                case ConflictChoice.UNRESOLVED:
                default:
                    string lt = string.nfill (marker_size, '<');
                    string eq = string.nfill (marker_size, '=');
                    string gt = string.nfill (marker_size, '>');
                    string cur_lbl = segment.current_label != "" ? " " + segment.current_label : " OURS";
                    string inc_lbl = segment.incoming_label != "" ? " " + segment.incoming_label : " THEIRS";
                    out_lines.add (lt + cur_lbl);
                    out_lines.add_all (segment.current_lines);
                    if (segment.base_lines != null) {
                        string pipe = string.nfill (marker_size, '|');
                        string b_lbl = segment.base_label != "" ? " " + segment.base_label : " BASE";
                        out_lines.add (pipe + b_lbl);
                        out_lines.add_all (segment.base_lines);
                    }
                    out_lines.add (eq);
                    out_lines.add_all (segment.incoming_lines);
                    out_lines.add (gt + inc_lbl);
                    break;
            }
            return out_lines;
        }
    }

    /** Inclusive-exclusive 0-based line range `[start_line, end_line)` for one region in a pane. */
    public class ConflictLineSpan : GLib.Object {
        public int region_index { get; construct; }
        public int start_line { get; construct; }
        public int end_line { get; construct; }

        public ConflictLineSpan (int region_index, int start_line, int end_line) {
            Object (region_index: region_index, start_line: start_line, end_line: end_line);
        }
    }

    private class ConflictUndoEntry : GLib.Object {
        public int region_index { get; construct; }
        public ConflictChoice old_choice { get; construct; }
        public Gee.ArrayList<string>? old_edited { get; private set; }
        public ConflictChoice new_choice { get; construct; }
        public Gee.ArrayList<string>? new_edited { get; set; }

        public ConflictUndoEntry (
            int region_index,
            ConflictChoice old_choice,
            Gee.ArrayList<string>? old_edited,
            ConflictChoice new_choice,
            Gee.ArrayList<string>? new_edited
        ) {
            Object (region_index: region_index, old_choice: old_choice, new_choice: new_choice);
            this.old_edited = copy_list (old_edited);
            this.new_edited = copy_list (new_edited);
        }

        private static Gee.ArrayList<string>? copy_list (Gee.List<string>? src) {
            if (src == null) {
                return null;
            }
            var cp = new Gee.ArrayList<string> ();
            cp.add_all (src);
            return cp;
        }
    }

    /**
     * Stateful 3-way conflict document holding parsed segments, per-region resolutions,
     * aligned base lines, undo/redo operation stack, navigation, and text rendering. No GTK.
     */
    public class ConflictDocument : GLib.Object {
        public Gee.ArrayList<ConflictSegment> segments { get; private set; }
        public Gee.ArrayList<ConflictRegionState> regions { get; private set; }
        public string line_ending { get; private set; }
        public bool trailing_newline { get; private set; }
        public bool has_mixed_line_endings { get; private set; }
        public int marker_size { get; private set; }

        public bool base_available { get; private set; default = false; }
        public string? base_unavailable_reason { get; private set; default = null; }
        public bool has_unresolved_markers {
            get { return unresolved_count > 0; }
        }
        public int region_count {
            get { return regions.size; }
        }
        /** Regions that are real conflicts (not auto-merged blocks). */
        public int conflict_region_count {
            get {
                int n = 0;
                foreach (var r in regions) {
                    if (!r.auto_merged) {
                        n++;
                    }
                }
                return n;
            }
        }
        public int unresolved_count { get; private set; default = 0; }
        public bool can_undo { get; private set; default = false; }
        public bool can_redo { get; private set; default = false; }

        public signal void changed ();
        public signal void region_changed (int region_index);

        private Gee.ArrayList<ConflictUndoEntry> undo_stack = new Gee.ArrayList<ConflictUndoEntry> ();
        private Gee.ArrayList<ConflictUndoEntry> redo_stack = new Gee.ArrayList<ConflictUndoEntry> ();
        private Gee.ArrayList<ConflictLineSpan> working_spans = new Gee.ArrayList<ConflictLineSpan> ();

        public ConflictDocument (ParsedConflictFile parsed) {
            this.segments = parsed.segments;
            this.line_ending = parsed.line_ending;
            this.trailing_newline = parsed.trailing_newline;
            this.has_mixed_line_endings = parsed.has_mixed_line_endings;
            this.marker_size = parsed.marker_size;
            this.regions = new Gee.ArrayList<ConflictRegionState> ();

            int idx = 0;
            bool any_inline_base = false;
            foreach (var seg in segments) {
                if (seg.kind == ConflictSegmentKind.CONFLICT) {
                    var st = new ConflictRegionState (idx++, seg);
                    if (st.aligned_base_lines != null) {
                        any_inline_base = true;
                    }
                    regions.add (st);
                }
            }
            if (any_inline_base) {
                base_available = true;
                base_unavailable_reason = null;
            } else {
                base_unavailable_reason = "Common base text has not been loaded.";
            }
            recompute_counts_and_spans ();
        }

        public void apply_base_regions (Gee.List<Gee.ArrayList<string>?>? base_list) {
            int n_conflicts = conflict_region_count;
            if (n_conflicts == 0) {
                base_available = false;
                base_unavailable_reason = "No inline conflict regions remaining in working file.";
                return;
            }
            if (base_list == null || base_list.size != n_conflicts) {
                int got = base_list != null ? base_list.size : 0;
                // Keep any inline diff3 base lines if present on all regions.
                bool all_inline = true;
                foreach (var reg in regions) {
                    if (!reg.auto_merged && reg.segment.base_lines == null) {
                        all_inline = false;
                        break;
                    }
                }
                if (all_inline) {
                    base_available = true;
                    base_unavailable_reason = null;
                } else {
                    base_available = false;
                    base_unavailable_reason =
                        "Base changes unavailable: file has %d conflict regions, but 3-way merge expected %d (some regions may already be resolved).".printf (
                            n_conflicts, got
                        );
                }
                return;
            }
            int b_idx = 0;
            foreach (var reg in regions) {
                if (reg.auto_merged) {
                    continue;
                }
                var src = base_list.get (b_idx++);
                var copy = new Gee.ArrayList<string> ();
                if (src != null) {
                    copy.add_all (src);
                }
                reg.aligned_base_lines = copy;
            }
            base_available = true;
            base_unavailable_reason = null;
        }

        /**
         * Shows the real Current and Incoming files (index stages 2 and 3) instead of only the
         * conflict sections: every block outside the conflicts where a side differs from the
         * merged text becomes an auto-merged region (see ConflictRegionState.auto_merged), so
         * the side panes show the whole side and the ribbons link every difference. Only before
         * any change; returns false, leaving the document as it was, when the sides do not line
         * up with the merged file (e.g. filters or hand edits around the markers).
         */
        public bool apply_side_texts (Gee.List<string> ours, Gee.List<string> theirs) {
            if (undo_stack.size > 0 || redo_stack.size > 0) {
                return false;
            }
            Gee.ArrayList<ConflictLineSpan> unused;
            var marker_ours = build_ours_lines (out unused);
            var marker_theirs = build_theirs_lines (out unused);
            var o_hunks = LineDiff.diff (marker_ours, ours);
            var t_hunks = LineDiff.diff (marker_theirs, theirs);
            if (o_hunks == null || t_hunks == null || (o_hunks.size == 0 && t_hunks.size == 0)) {
                return false;
            }
            // Common segments sit at the same place in the merged, Current-only and
            // Incoming-only line lists: positions per side, to map the hunks onto them.
            var o_pos = new Gee.ArrayList<int> ();
            var t_pos = new Gee.ArrayList<int> ();
            int op = 0, tp = 0;
            foreach (var seg in segments) {
                o_pos.add (op);
                t_pos.add (tp);
                if (seg.kind == ConflictSegmentKind.COMMON) {
                    op += seg.lines.size;
                    tp += seg.lines.size;
                } else {
                    op += seg.current_lines.size;
                    tp += seg.incoming_lines.size;
                }
            }
            var o_by_seg = hunks_by_common_segment (o_hunks, o_pos);
            var t_by_seg = hunks_by_common_segment (t_hunks, t_pos);
            if (o_by_seg == null || t_by_seg == null) {
                return false;
            }

            var old_segments = segments;
            var old_regions = regions;
            var new_segments = new Gee.ArrayList<ConflictSegment> ();
            var new_regions = new Gee.ArrayList<ConflictRegionState> ();
            int o_shift = 0, t_shift = 0;   // side lines added before the current segment
            for (int si = 0; si < segments.size; si++) {
                var seg = segments.get (si);
                if (seg.kind != ConflictSegmentKind.COMMON) {
                    new_segments.add (seg);
                    new_regions.add (new ConflictRegionState (new_regions.size, seg));
                    continue;
                }
                var oh = o_by_seg.get (si);
                var th = t_by_seg.get (si);
                int base_o = o_pos.get (si), base_t = t_pos.get (si);
                // Blocks: hunks of either side that overlap or touch, in segment-local lines.
                int oi = 0, ti = 0, cursor = 0;
                while (oi < oh.size || ti < th.size) {
                    int o_first = oi, t_first = ti;
                    bool take_o = ti >= th.size
                        || (oi < oh.size && oh.get (oi).a_start - base_o <= th.get (ti).a_start - base_t);
                    var h0 = take_o ? oh.get (oi++) : th.get (ti++);
                    int b_start = h0.a_start - (take_o ? base_o : base_t);
                    int b_end = h0.a_end - (take_o ? base_o : base_t);
                    bool grew = true;
                    while (grew) {
                        grew = false;
                        while (oi < oh.size && oh.get (oi).a_start - base_o <= b_end) {
                            b_end = int.max (b_end, oh.get (oi++).a_end - base_o);
                            grew = true;
                        }
                        while (ti < th.size && th.get (ti).a_start - base_t <= b_end) {
                            b_end = int.max (b_end, th.get (ti++).a_end - base_t);
                            grew = true;
                        }
                    }
                    // A block right against a conflict section would share its edges in the
                    // editor; leave such files as they were.
                    if ((b_start == 0 && si > 0) || (b_end == seg.lines.size && si + 1 < segments.size)) {
                        return false;
                    }
                    // Side shifts of the hunks before this block, then lines of the block.
                    int o_delta = 0, t_delta = 0;
                    for (int i = o_first; i < oi; i++) {
                        o_delta += oh.get (i).delta;
                    }
                    for (int i = t_first; i < ti; i++) {
                        t_delta += th.get (i).delta;
                    }
                    int o_from = base_o + o_shift + b_start;
                    int t_from = base_t + t_shift + b_start;
                    var cur = slice (ours, o_from, o_from + (b_end - b_start) + o_delta);
                    var inc = slice (theirs, t_from, t_from + (b_end - b_start) + t_delta);
                    var merged = slice (seg.lines, b_start, b_end);
                    if (cur == null || inc == null || merged == null) {
                        return false;
                    }
                    if (b_start > cursor) {
                        new_segments.add (new ConflictSegment.common (slice (seg.lines, cursor, b_start)));
                    }
                    var auto_seg = new ConflictSegment.conflict (cur, null, inc, "", "", "");
                    var reg = new ConflictRegionState (new_regions.size, auto_seg);
                    reg.auto_merged = true;
                    if (lists_equal (merged, cur)) {
                        reg.choice = ConflictChoice.CURRENT;
                    } else if (lists_equal (merged, inc)) {
                        reg.choice = ConflictChoice.INCOMING;
                    } else {
                        reg.edited_lines = merged;
                        reg.choice = ConflictChoice.EDITED;
                    }
                    new_segments.add (auto_seg);
                    new_regions.add (reg);
                    o_shift += o_delta;
                    t_shift += t_delta;
                    cursor = b_end;
                }
                if (cursor < seg.lines.size || (cursor == 0 && seg.lines.size == 0)) {
                    new_segments.add (new ConflictSegment.common (slice (seg.lines, cursor, seg.lines.size)));
                }
            }

            var old_working = build_working_lines ();
            segments = new_segments;
            regions = new_regions;
            Gee.ArrayList<ConflictLineSpan> unused2;
            if (!lists_equal (build_ours_lines (out unused2), ours)
                || !lists_equal (build_theirs_lines (out unused2), theirs)
                || !lists_equal (build_working_lines (), old_working)) {
                segments = old_segments;
                regions = old_regions;
                return false;
            }
            recompute_counts_and_spans ();
            return true;
        }

        /*
         * Hunks per common segment index (list per segment, empty for conflicts), from hunks
         * over a side-only line list whose segments start at `pos`; null when a hunk touches
         * a conflict section, which then no longer lines up.
         */
        private Gee.ArrayList<Gee.ArrayList<LineDiffHunk>>? hunks_by_common_segment (
            Gee.List<LineDiffHunk> hunks, Gee.List<int> pos
        ) {
            var out_list = new Gee.ArrayList<Gee.ArrayList<LineDiffHunk>> ();
            for (int i = 0; i < segments.size; i++) {
                out_list.add (new Gee.ArrayList<LineDiffHunk> ());
            }
            int si = 0;
            foreach (var h in hunks) {
                bool placed = false;
                while (si < segments.size) {
                    var seg = segments.get (si);
                    int start = pos.get (si);
                    int end = (si + 1 < segments.size) ? pos.get (si + 1)
                        : start + (seg.kind == ConflictSegmentKind.COMMON ? seg.lines.size : 0);
                    if (seg.kind == ConflictSegmentKind.COMMON && h.a_start >= start && h.a_end <= end) {
                        out_list.get (si).add (h);
                        placed = true;
                        break;
                    }
                    if (h.a_start >= end && !(h.a_start == end && h.a_end == end && seg.kind == ConflictSegmentKind.COMMON)) {
                        si++;
                        continue;
                    }
                    break;
                }
                if (!placed) {
                    return null;
                }
            }
            return out_list;
        }

        private static Gee.ArrayList<string>? slice (Gee.List<string> src, int from, int to) {
            if (from < 0 || to < from || to > src.size) {
                return null;
            }
            var out_lines = new Gee.ArrayList<string> ();
            for (int i = from; i < to; i++) {
                out_lines.add (src.get (i));
            }
            return out_lines;
        }

        public void resolve_region (
            int region_index,
            ConflictChoice choice,
            Gee.List<string>? custom_lines = null
        ) {
            if (region_index < 0 || region_index >= regions.size) {
                return;
            }
            var reg = regions.get (region_index);
            var old_choice = reg.choice;
            var old_edited = reg.edited_lines;

            Gee.ArrayList<string>? new_edited = null;
            if (choice == ConflictChoice.EDITED && custom_lines != null) {
                new_edited = new Gee.ArrayList<string> ();
                new_edited.add_all (custom_lines);
            }
            if (old_choice == choice && lists_equal (old_edited, new_edited)) {
                return;
            }

            undo_stack.add (new ConflictUndoEntry (region_index, old_choice, old_edited, choice, new_edited));
            redo_stack.clear ();
            reg.choice = choice;
            reg.edited_lines = new_edited;
            recompute_counts_and_spans ();
            region_changed (region_index);
            changed ();
        }

        /** True when taking both sides of the region gives more than either side alone. */
        public bool both_sides_suitable (int region_index) {
            if (region_index < 0 || region_index >= regions.size) {
                return false;
            }
            var seg = regions.get (region_index).segment;
            return seg.current_lines.size > 0 && seg.incoming_lines.size > 0
                && !lists_equal (seg.current_lines, seg.incoming_lines);
        }

        /**
         * What applying one side (`current_side`: Current, else Incoming) of a region to the
         * merged result does from where the region stands now:
         *  - unresolved: that side is taken;
         *  - resolved with the other side: this side is appended after it when both sides are
         *    suitable together (see both_sides_suitable), otherwise this side replaces it;
         *  - this side already taken, both sides taken, or edited by hand: nothing (UNRESOLVED).
         */
        public ConflictChoice side_take_choice (int region_index, bool current_side) {
            if (region_index < 0 || region_index >= regions.size) {
                return ConflictChoice.UNRESOLVED;
            }
            var reg = regions.get (region_index);
            var seg = reg.segment;
            ConflictChoice mine = current_side ? ConflictChoice.CURRENT : ConflictChoice.INCOMING;
            ConflictChoice other = current_side ? ConflictChoice.INCOMING : ConflictChoice.CURRENT;
            if (reg.auto_merged) {
                // A merged block: the side simply replaces the merged text where it differs.
                var side = current_side ? seg.current_lines : seg.incoming_lines;
                return lists_equal (side, reg.effective_lines (marker_size)) ? ConflictChoice.UNRESOLVED : mine;
            }
            if (reg.choice == ConflictChoice.UNRESOLVED) {
                return mine;
            }
            if (reg.choice != other) {
                return ConflictChoice.UNRESOLVED;
            }
            if (both_sides_suitable (region_index)) {
                return current_side ? ConflictChoice.INCOMING_THEN_CURRENT : ConflictChoice.CURRENT_THEN_INCOMING;
            }
            return lists_equal (seg.current_lines, seg.incoming_lines) ? ConflictChoice.UNRESOLVED : mine;
        }

        /** Returns true if any line looks like an unresolved conflict marker (`<<<`, `===`, `>>>`, `|||`). */
        public static bool lines_contain_markers (Gee.List<string> lines, int marker_size) {
            int n = int.max (7, marker_size);
            string lt = string.nfill (n, '<');
            string gt = string.nfill (n, '>');
            string eq = string.nfill (n, '=');
            string pipe = string.nfill (n, '|');
            foreach (string ln in lines) {
                if (ln.has_prefix (lt + " ") || ln == lt
                    || ln.has_prefix (gt + " ") || ln == gt
                    || ln.has_prefix (pipe + " ") || ln == pipe
                    || ln == eq) {
                    return true;
                }
            }
            return false;
        }

        /** Updates a region from a live TextBuffer without triggering a full re-render. */
        public void mark_region_edited_silently (int region_index, Gee.List<string> custom_lines) {
            if (region_index < 0 || region_index >= regions.size) {
                return;
            }
            var reg = regions.get (region_index);
            var new_edited = new Gee.ArrayList<string> ();
            new_edited.add_all (custom_lines);
            // Text as the region already renders it (e.g. re-read after an undo elsewhere):
            // keep its choice, so a side taken from the ribbon stays one and not "edited".
            if (reg.choice != ConflictChoice.UNRESOLVED && lists_equal (reg.effective_lines (marker_size), new_edited)) {
                return;
            }
            ConflictChoice next_choice = lines_contain_markers (new_edited, marker_size)
                ? ConflictChoice.UNRESOLVED
                : ConflictChoice.EDITED;
            if (reg.choice == next_choice && lists_equal (reg.edited_lines, new_edited)) {
                return;
            }
            if (undo_stack.size > 0) {
                var top = undo_stack.get (undo_stack.size - 1);
                if (top.region_index == region_index && top.new_choice == next_choice
                    && reg.choice == next_choice) {
                    top.new_edited = new_edited;
                } else {
                    undo_stack.add (new ConflictUndoEntry (
                        region_index, reg.choice, copy_lines (reg.edited_lines),
                        next_choice, copy_lines (new_edited)
                    ));
                }
            } else {
                undo_stack.add (new ConflictUndoEntry (
                    region_index, reg.choice, copy_lines (reg.edited_lines),
                    next_choice, copy_lines (new_edited)
                ));
            }
            redo_stack.clear ();
            reg.choice = next_choice;
            reg.edited_lines = (next_choice == ConflictChoice.UNRESOLVED) ? null : new_edited;
            recompute_counts_and_spans ();
        }

        public bool undo () {
            if (undo_stack.size == 0) {
                return false;
            }
            var entry = undo_stack.remove_at (undo_stack.size - 1);
            var reg = regions.get (entry.region_index);
            reg.choice = entry.old_choice;
            reg.edited_lines = copy_lines (entry.old_edited);
            redo_stack.add (entry);
            recompute_counts_and_spans ();
            region_changed (entry.region_index);
            changed ();
            return true;
        }

        public bool redo () {
            if (redo_stack.size == 0) {
                return false;
            }
            var entry = redo_stack.remove_at (redo_stack.size - 1);
            var reg = regions.get (entry.region_index);
            reg.choice = entry.new_choice;
            reg.edited_lines = copy_lines (entry.new_edited);
            undo_stack.add (entry);
            recompute_counts_and_spans ();
            region_changed (entry.region_index);
            changed ();
            return true;
        }

        /** Converts LF-only TextBuffer contents back to the file's original EOL and trailing newline. */
        public string convert_lf_buffer_to_disk (string lf_text) {
            if (lf_text == "") {
                if (trailing_newline && segments.size > 0) {
                    return line_ending;
                }
                return "";
            }
            string converted = (line_ending == "\n") ? lf_text : lf_text.replace ("\n", line_ending);
            if (trailing_newline) {
                converted += line_ending;
            }
            return converted;
        }

        public string render () {
            var lines = build_working_lines ();
            if (lines.size == 0) {
                return "";
            }
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < lines.size; i++) {
                if (i > 0) {
                    sb.append (line_ending);
                }
                sb.append (lines.get (i));
            }
            if (trailing_newline) {
                sb.append (line_ending);
            }
            return sb.str;
        }

        public Gee.ArrayList<string> build_working_lines () {
            var all = new Gee.ArrayList<string> ();
            int r_idx = 0;
            foreach (var seg in segments) {
                if (seg.kind == ConflictSegmentKind.COMMON) {
                    all.add_all (seg.lines);
                } else {
                    var reg = regions.get (r_idx++);
                    all.add_all (reg.effective_lines (marker_size));
                }
            }
            return all;
        }

        public Gee.ArrayList<string> build_ours_lines (out Gee.ArrayList<ConflictLineSpan> spans) {
            spans = new Gee.ArrayList<ConflictLineSpan> ();
            var all = new Gee.ArrayList<string> ();
            int r_idx = 0;
            foreach (var seg in segments) {
                if (seg.kind == ConflictSegmentKind.COMMON) {
                    all.add_all (seg.lines);
                } else {
                    int s = all.size;
                    all.add_all (seg.current_lines);
                    int e = all.size;
                    spans.add (new ConflictLineSpan (r_idx++, s, e));
                }
            }
            return all;
        }

        public Gee.ArrayList<string> build_theirs_lines (out Gee.ArrayList<ConflictLineSpan> spans) {
            spans = new Gee.ArrayList<ConflictLineSpan> ();
            var all = new Gee.ArrayList<string> ();
            int r_idx = 0;
            foreach (var seg in segments) {
                if (seg.kind == ConflictSegmentKind.COMMON) {
                    all.add_all (seg.lines);
                } else {
                    int s = all.size;
                    all.add_all (seg.incoming_lines);
                    int e = all.size;
                    spans.add (new ConflictLineSpan (r_idx++, s, e));
                }
            }
            return all;
        }

        public Gee.List<ConflictLineSpan> get_working_spans () {
            return working_spans.read_only_view;
        }

        /* Test hook: tests check where conflict navigation lands. */
        public int first_line_of_region (int region_index) {
            if (region_index < 0 || region_index >= working_spans.size) {
                return -1;
            }
            return working_spans.get (region_index).start_line;
        }

        public int region_at_line (int line) {
            foreach (var sp in working_spans) {
                if (sp.end_line > sp.start_line) {
                    if (line >= sp.start_line && line < sp.end_line) {
                        return sp.region_index;
                    }
                } else if (line == sp.start_line) {
                    return sp.region_index;
                }
            }
            return -1;
        }

        public int next_conflict (int from_line) {
            if (unresolved_count == 0) {
                return -1;
            }
            foreach (var sp in working_spans) {
                if (!regions.get (sp.region_index).is_resolved && sp.start_line > from_line) {
                    return sp.start_line;
                }
            }
            foreach (var sp in working_spans) {
                if (!regions.get (sp.region_index).is_resolved) {
                    return sp.start_line;
                }
            }
            return -1;
        }

        public int prev_conflict (int from_line) {
            if (unresolved_count == 0) {
                return -1;
            }
            for (int i = working_spans.size - 1; i >= 0; i--) {
                var sp = working_spans.get (i);
                if (!regions.get (sp.region_index).is_resolved && sp.start_line < from_line) {
                    return sp.start_line;
                }
            }
            for (int i = working_spans.size - 1; i >= 0; i--) {
                var sp = working_spans.get (i);
                if (!regions.get (sp.region_index).is_resolved) {
                    return sp.start_line;
                }
            }
            return -1;
        }

        public int next_change (int from_line) {
            if (working_spans.size == 0) {
                return -1;
            }
            foreach (var sp in working_spans) {
                if (sp.start_line > from_line) {
                    return sp.start_line;
                }
            }
            return working_spans.get (0).start_line;
        }

        public int prev_change (int from_line) {
            if (working_spans.size == 0) {
                return -1;
            }
            for (int i = working_spans.size - 1; i >= 0; i--) {
                var sp = working_spans.get (i);
                if (sp.start_line < from_line) {
                    return sp.start_line;
                }
            }
            return working_spans.get (working_spans.size - 1).start_line;
        }

        private void recompute_counts_and_spans () {
            int unres = 0;
            foreach (var r in regions) {
                if (!r.is_resolved) {
                    unres++;
                }
            }
            unresolved_count = unres;
            can_undo = undo_stack.size > 0;
            can_redo = redo_stack.size > 0;

            working_spans.clear ();
            int line = 0;
            int r_idx = 0;
            foreach (var seg in segments) {
                if (seg.kind == ConflictSegmentKind.COMMON) {
                    line += seg.lines.size;
                } else {
                    var reg = regions.get (r_idx);
                    var eff = reg.effective_lines (marker_size);
                    working_spans.add (new ConflictLineSpan (r_idx, line, line + eff.size));
                    line += eff.size;
                    r_idx++;
                }
            }
        }

        private static Gee.ArrayList<string>? copy_lines (Gee.List<string>? src) {
            if (src == null) {
                return null;
            }
            var cp = new Gee.ArrayList<string> ();
            cp.add_all (src);
            return cp;
        }

        private static bool lists_equal (Gee.List<string>? a, Gee.List<string>? b) {
            if (a == null && b == null) {
                return true;
            }
            if (a == null || b == null || a.size != b.size) {
                return false;
            }
            for (int i = 0; i < a.size; i++) {
                if (a.get (i) != b.get (i)) {
                    return false;
                }
            }
            return true;
        }
    }
}
