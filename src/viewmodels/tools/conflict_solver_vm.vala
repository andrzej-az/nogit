using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Commit metadata and ancestry hints for resolving a mode-160000 submodule pointer conflict.
     */
    public class SubmoduleConflictState : GLib.Object {
        public string sub_path { get; construct; }
        public Oid? base_oid { get; private set; }
        public Oid? ours_oid { get; private set; }
        public Oid? theirs_oid { get; private set; }
        public Commit? base_commit { get; set; default = null; }
        public Commit? ours_commit { get; set; default = null; }
        public Commit? theirs_commit { get; set; default = null; }
        public bool current_in_incoming { get; set; default = false; }
        public bool incoming_in_current { get; set; default = false; }
        public string contains_hint { get; set; default = ""; }
        public Gee.ArrayList<Commit> recent_commits { get; private set; default = new Gee.ArrayList<Commit> (); }

        public bool has_base { get { return base_oid != null; } }
        public bool has_ours { get { return ours_oid != null; } }
        public bool has_theirs { get { return theirs_oid != null; } }

        public SubmoduleConflictState (string sub_path, Oid? base_oid, Oid? ours_oid, Oid? theirs_oid) {
            Object (sub_path: sub_path);
            this.base_oid = base_oid;
            this.ours_oid = ours_oid;
            this.theirs_oid = theirs_oid;
        }
    }

    /**
     * ViewModel for Conflict Solver (`tool_conflict_solver.ui`):
     * loads conflicted stages & working file off the main loop, maintains a {@link ConflictDocument},
     * classifies file-level conflicts (binary / delete-modify / symlink / submodule / malformed),
     * saves via {@link WorktreeWriter} with changed-on-disk detection, stages on 0 remaining markers,
     * and steps across conflicted files until Continue is ready. No GTK.
     */
    public class ConflictSolverViewModel : RepositoryViewModel, EditableBufferModel, DirtyClosable {
        public SettingsService settings { get; construct; }

        public string current_path { get; private set; default = ""; }
        public int current_file_index { get; private set; default = 0; }
        public int file_count { get; private set; default = 0; }
        public bool can_prev_file { get; private set; default = false; }
        public bool can_next_file { get; private set; default = false; }
        public Gee.ArrayList<string> conflicted_files { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.ArrayList<string> file_switcher_items { get; private set; default = new Gee.ArrayList<string> (); }

        public string window_title { get; private set; default = ""; }
        public string ours_title { get; private set; default = ""; }
        public string theirs_title { get; private set; default = ""; }
        public string status_text { get; private set; default = ""; }
        public string summary_text { get; private set; default = ""; }
        public string conflict_badge_text { get; private set; default = ""; }

        public bool loading { get; private set; default = false; }
        public bool dirty { get; private set; default = false; }
        public bool can_save { get; private set; default = false; }
        public bool can_undo { get; private set; default = false; }
        public bool can_redo { get; private set; default = false; }
        public bool file_level_only { get; private set; default = false; }
        public bool is_submodule_conflict { get; private set; default = false; }
        public bool submodule_checkout { get; set; default = true; }
        public SubmoduleConflictState? submodule_state { get; private set; default = null; }
        public bool show_base_changes { get; set; default = false; }
        public bool base_available { get; private set; default = false; }
        public string base_tooltip { get; private set; default = ""; }
        public bool ignore_whitespace { get; set; default = false; }
        public bool all_conflicts_resolved { get; private set; default = false; }
        public string all_resolved_prompt { get; private set; default = ""; }
        public bool can_continue_operation { get; private set; default = false; }

        public ConflictClassification? classification { get; private set; default = null; }
        public string ours_desc { get; private set; default = ""; }
        public string base_desc { get; private set; default = ""; }
        public string theirs_desc { get; private set; default = ""; }

        public ConflictDocument? document { get; private set; default = null; }
        public Gee.ArrayList<string> ours_lines { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.ArrayList<string> theirs_lines { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.ArrayList<string> working_lines { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.ArrayList<ConflictLineSpan> ours_spans { get; private set; default = new Gee.ArrayList<ConflictLineSpan> (); }
        public Gee.ArrayList<ConflictLineSpan> theirs_spans { get; private set; default = new Gee.ArrayList<ConflictLineSpan> (); }
        public string line_ending { get; private set; default = "\n"; }

        public signal void file_list_changed ();
        public signal void document_loaded ();
        public signal void regions_updated ();
        public signal void region_replaced (int region_index);
        public signal void region_edited ();
        public signal void base_regions_updated ();
        public signal void disk_conflict_detected (string path);
        public signal void save_failed (string title, string body);

        private WorktreeWriter writer;
        private WorktreeSnapshot? loaded_snapshot = null;
        private GLib.Bytes? loaded_base_bytes = null;
        private EditTextProviderBox? text_provider_box = null;
        private GLib.Cancellable? load_cancel = null;
        private int load_seq = 0;
        private string? requested_path = null;
        private bool internal_sync = false;

        public ConflictSolverViewModel (
            RepositorySession session,
            SettingsService settings,
            FileTarget? target = null
        ) {
            Object (session: session, settings: settings);
            window_title = _("Conflict Solver");
            ours_title = _("Current");
            theirs_title = _("Incoming");
            status_text = _("Ready");
            conflict_badge_text = _("0 Conflicts");
            base_tooltip = _("Show or hide changes from common base");
            writer = session.worktree_writer ?? new GioWorktreeWriter ();
            requested_path = (target != null && target.path != "") ? target.path : null;
            rebuild_conflicted_list ();
            string? initial = pick_initial_path ();
            if (initial != null) {
                load_file.begin (initial);
            } else {
                update_empty_state ();
            }
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
                load_cancel = null;
            }
            if (document != null) {
                document.changed.disconnect (on_document_changed);
                document.region_changed.disconnect (on_document_region_changed);
                document = null;
            }
            base.dispose_vm ();
        }

        // ---- DirtyClosable & EditableBufferModel -----------------------------------------------

        public bool is_dirty () {
            return dirty;
        }

        public string dirty_target_name () {
            return current_path != "" ? GLib.Path.get_basename (current_path) : "file";
        }

        public void discard_edits () {
            dirty = false;
            can_save = false;
        }

        public void set_buffer_text_provider (owned EditTextProvider? provider) {
            text_provider_box = (provider == null) ? null : new EditTextProviderBox ((owned) provider);
        }

        public void set_buffer_dirty (bool is_dirty) {
            if (internal_sync) {
                return;
            }
            dirty = is_dirty;
            can_save = !file_level_only && current_path != "" && !loading;
            update_titles_and_badges ();
        }

        private string current_merged_text () {
            if (text_provider_box != null) {
                string raw = text_provider_box.provider () ?? "";
                return (document != null) ? document.convert_lf_buffer_to_disk (raw) : raw;
            }
            return document != null ? document.render () : "";
        }

        // ---- Session tracking ------------------------------------------------------------------

        protected override void on_status_changed () {
            rebuild_conflicted_list ();
        }

        protected override void on_operation_changed () {
            rebuild_conflicted_list ();
            update_titles_and_badges ();
        }

        private void rebuild_conflicted_list () {
            var paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            if (session.status != null) {
                foreach (var e in session.status.entries) {
                    if (e.conflict != ConflictKind.NONE && !seen.contains (e.path)) {
                        seen.add (e.path);
                        paths.add (e.path);
                    }
                }
            }
            foreach (string p in session.operation.conflicted_paths) {
                if (!seen.contains (p)) {
                    seen.add (p);
                    paths.add (p);
                }
            }

            conflicted_files = paths;
            file_count = paths.size;

            var items = new Gee.ArrayList<string> ();
            int idx = 0;
            for (int i = 0; i < paths.size; i++) {
                string p = paths.get (i);
                if (p == current_path) {
                    idx = i;
                }
                /* TRANSLATORS: conflicted file picker item: file name, position, total. */
                items.add (_("%s (%d of %d)").printf (GLib.Path.get_basename (p), i + 1, paths.size));
            }
            if (items.size == 0) {
                items.add ("No conflicted files");
            }
            file_switcher_items = items;
            current_file_index = (paths.size > 0) ? idx : 0;
            can_prev_file = (paths.size > 1 && current_file_index > 0);
            can_next_file = (paths.size > 1 && current_file_index < paths.size - 1);
            file_list_changed ();
        }

        private string? pick_initial_path () {
            if (requested_path != null && requested_path in conflicted_files) {
                return requested_path;
            }
            if (requested_path != null && conflicted_files.size == 0) {
                return requested_path;
            }
            return (conflicted_files.size > 0) ? conflicted_files.get (0) : null;
        }

        private void update_empty_state () {
            current_path = "";
            file_level_only = false;
            is_submodule_conflict = false;
            submodule_state = null;
            document = null;
            ours_lines = new Gee.ArrayList<string> ();
            theirs_lines = new Gee.ArrayList<string> ();
            working_lines = new Gee.ArrayList<string> ();
            ours_spans = new Gee.ArrayList<ConflictLineSpan> ();
            theirs_spans = new Gee.ArrayList<ConflictLineSpan> ();
            check_all_resolved_prompt ();
            update_titles_and_badges ();
            document_loaded ();
        }

        // ---- Navigation & selection across conflicted files ------------------------------------

        public async void select_file (string path) {
            if (path == "" || path == current_path) {
                return;
            }
            dirty = false;
            yield load_file (path);
        }

        public async void prev_file () {
            if (current_file_index > 0 && current_file_index - 1 < conflicted_files.size) {
                yield select_file (conflicted_files.get (current_file_index - 1));
            }
        }

        public async void next_file () {
            if (current_file_index + 1 < conflicted_files.size) {
                yield select_file (conflicted_files.get (current_file_index + 1));
            }
        }

        public async void reload () {
            if (current_path != "") {
                dirty = false;
                yield load_file (current_path);
            }
        }

        // ---- Threaded conflict loading ---------------------------------------------------------

        private class ThreadLoadInput : GLib.Object {
            public GLib.Bytes ours_bytes;
            public GLib.Bytes? base_bytes;
            public GLib.Bytes theirs_bytes;
            public GLib.Bytes working_bytes;
            public int marker_size;
            public ConflictEntry? entry;
            public ConflictKind status_kind;

            public ThreadLoadInput (
                GLib.Bytes ours_bytes,
                GLib.Bytes? base_bytes,
                GLib.Bytes theirs_bytes,
                GLib.Bytes working_bytes,
                int marker_size,
                ConflictEntry? entry,
                ConflictKind status_kind
            ) {
                this.ours_bytes = ours_bytes;
                this.base_bytes = base_bytes;
                this.theirs_bytes = theirs_bytes;
                this.working_bytes = working_bytes;
                this.marker_size = marker_size;
                this.entry = entry;
                this.status_kind = status_kind;
            }
        }

        private class ThreadLoadOutput : GLib.Object {
            public ConflictClassification classification;
            public ConflictDocument? document;
            public Gee.ArrayList<string> ours_lines;
            public Gee.ArrayList<string> theirs_lines;
            public Gee.ArrayList<string> working_lines;
            public Gee.ArrayList<ConflictLineSpan> ours_spans;
            public Gee.ArrayList<ConflictLineSpan> theirs_spans;
            public string line_ending;

            public ThreadLoadOutput (
                ConflictClassification classification,
                ConflictDocument? document,
                Gee.ArrayList<string> ours_lines,
                Gee.ArrayList<string> theirs_lines,
                Gee.ArrayList<string> working_lines,
                Gee.ArrayList<ConflictLineSpan> ours_spans,
                Gee.ArrayList<ConflictLineSpan> theirs_spans,
                string line_ending
            ) {
                this.classification = classification;
                this.document = document;
                this.ours_lines = ours_lines;
                this.theirs_lines = theirs_lines;
                this.working_lines = working_lines;
                this.ours_spans = ours_spans;
                this.theirs_spans = theirs_spans;
                this.line_ending = line_ending;
            }
        }

        public async void load_file (string path) {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            int seq = ++load_seq;

            current_path = path;
            loading = true;
            all_conflicts_resolved = false;
            rebuild_conflicted_list ();
            update_titles_and_badges ();

            ConflictEntry? entry = null;
            try {
                var cset = yield session.backend.conflicts (session.info, cancel);
                foreach (var e in cset.entries) {
                    if (e.path == path) {
                        entry = e;
                        break;
                    }
                }
            } catch (GLib.Error e) {
                // fall back
            }
            if (cancel.is_cancelled () || seq != load_seq) {
                return;
            }

            ConflictKind status_kind = ConflictKind.BOTH_MODIFIED;
            if (session.status != null) {
                foreach (var se in session.status.entries) {
                    if (se.path == path && se.conflict != ConflictKind.NONE) {
                        status_kind = se.conflict;
                        break;
                    }
                }
            }

            int marker_sz = 7;
            try {
                marker_sz = yield session.backend.conflict_marker_size (session.info, path, cancel);
            } catch (GLib.Error e) {
                marker_sz = 7;
            }

            bool is_sub_entry = (entry != null && ((entry.ours != null && entry.ours.mode == "160000")
                || (entry.base_entry != null && entry.base_entry.mode == "160000")
                || (entry.theirs != null && entry.theirs.mode == "160000")));

            var ours_bytes = new GLib.Bytes ({});
            GLib.Bytes? base_bytes = null;
            var theirs_bytes = new GLib.Bytes ({});
            var working_bytes = new GLib.Bytes ({});
            loaded_snapshot = null;

            if (!is_sub_entry) {
                // Fetch all 3 index stages and working tree snapshot concurrently.
                int remaining = 0;
                bool yielded = false;
                GLib.SourceFunc resume = load_file.callback;

                if (entry == null || entry.ours != null) {
                    remaining++;
                    session.backend.read_blob.begin (
                        session.info, new BlobSpec (BlobKind.INDEX_STAGE, path, null, 2), cancel,
                        (o, r) => {
                            try {
                                ours_bytes = session.backend.read_blob.end (r);
                            } catch (GLib.Error e) {}
                            if (--remaining == 0 && yielded) resume ();
                        }
                    );
                }
                if (entry != null && entry.base_entry != null) {
                    remaining++;
                    session.backend.read_blob.begin (
                        session.info, new BlobSpec (BlobKind.INDEX_STAGE, path, null, 1), cancel,
                        (o, r) => {
                            try {
                                base_bytes = session.backend.read_blob.end (r);
                            } catch (GLib.Error e) {}
                            if (--remaining == 0 && yielded) resume ();
                        }
                    );
                }
                if (entry == null || entry.theirs != null) {
                    remaining++;
                    session.backend.read_blob.begin (
                        session.info, new BlobSpec (BlobKind.INDEX_STAGE, path, null, 3), cancel,
                        (o, r) => {
                            try {
                                theirs_bytes = session.backend.read_blob.end (r);
                            } catch (GLib.Error e) {}
                            if (--remaining == 0 && yielded) resume ();
                        }
                    );
                }
                remaining++;
                writer.read.begin (session.info, path, -1, cancel, (o, r) => {
                    try {
                        loaded_snapshot = writer.read.end (r);
                        working_bytes = loaded_snapshot.bytes;
                        if (--remaining == 0 && yielded) resume ();
                    } catch (GLib.Error e) {
                        session.backend.read_blob.begin (
                            session.info, new BlobSpec (BlobKind.WORKTREE, path), cancel,
                            (o2, r2) => {
                                try {
                                    working_bytes = session.backend.read_blob.end (r2);
                                } catch (GLib.Error e2) {
                                    working_bytes = new GLib.Bytes ({});
                                }
                                if (--remaining == 0 && yielded) resume ();
                            }
                        );
                    }
                });
                if (remaining > 0) {
                    yielded = true;
                    yield;
                }
            }

            if (cancel.is_cancelled () || seq != load_seq) {
                return;
            }

            ours_desc = format_side_desc (entry != null ? entry.ours : null, ours_bytes, _("Current"));
            base_desc = format_side_desc (entry != null ? entry.base_entry : null, base_bytes, _("Base"));
            theirs_desc = format_side_desc (entry != null ? entry.theirs : null, theirs_bytes, _("Incoming"));

            var input = new ThreadLoadInput (
                ours_bytes, base_bytes, theirs_bytes, working_bytes, marker_sz, entry, status_kind
            );

            ThreadLoadOutput? out_data = null;
            try {
                out_data = yield AsyncUtil.run_in_thread<ThreadLoadOutput> (() => {
                    var parsed = ConflictRegionParser.parse_bytes (input.working_bytes, input.marker_size);
                    var cls = ConflictClassification.classify (
                        input.entry,
                        input.status_kind,
                        input.ours_bytes,
                        input.base_bytes,
                        input.theirs_bytes,
                        input.working_bytes,
                        parsed
                    );
                    if (cls.mode == ConflictFileMode.FILE_LEVEL || cls.mode == ConflictFileMode.SUBMODULE) {
                        return new ThreadLoadOutput (
                            cls,
                            null,
                            new Gee.ArrayList<string> (),
                            new Gee.ArrayList<string> (),
                            new Gee.ArrayList<string> (),
                            new Gee.ArrayList<ConflictLineSpan> (),
                            new Gee.ArrayList<ConflictLineSpan> (),
                            parsed.line_ending
                        );
                    }
                    var doc = new ConflictDocument (parsed);
                    Gee.ArrayList<ConflictLineSpan> o_spans;
                    Gee.ArrayList<ConflictLineSpan> t_spans;
                    var o_lines = doc.build_ours_lines (out o_spans);
                    var t_lines = doc.build_theirs_lines (out t_spans);
                    var w_lines = doc.build_working_lines ();
                    return new ThreadLoadOutput (
                        cls, doc, o_lines, t_lines, w_lines, o_spans, t_spans, parsed.line_ending
                    );
                }, cancel);
            } catch (GLib.Error e) {
                loading = false;
                return;
            }

            if (cancel.is_cancelled () || seq != load_seq || out_data == null) {
                return;
            }

            if (document != null) {
                document.changed.disconnect (on_document_changed);
                document.region_changed.disconnect (on_document_region_changed);
            }
            loaded_base_bytes = base_bytes;
            classification = out_data.classification;
            file_level_only = (classification.mode == ConflictFileMode.FILE_LEVEL);
            is_submodule_conflict = (classification.mode == ConflictFileMode.SUBMODULE);
            if (is_submodule_conflict && entry != null) {
                var st = new SubmoduleConflictState (
                    path,
                    entry.base_entry != null ? entry.base_entry.oid : (Oid?) null,
                    entry.ours != null ? entry.ours.oid : (Oid?) null,
                    entry.theirs != null ? entry.theirs.oid : (Oid?) null
                );
                yield populate_submodule_conflict_state (st, cancel);
                if (cancel.is_cancelled () || seq != load_seq) {
                    return;
                }
                submodule_state = st;
            } else {
                submodule_state = null;
            }
            document = out_data.document;
            if (document != null) {
                document.changed.connect (on_document_changed);
                document.region_changed.connect (on_document_region_changed);
            }
            ours_lines = out_data.ours_lines;
            theirs_lines = out_data.theirs_lines;
            working_lines = out_data.working_lines;
            ours_spans = out_data.ours_spans;
            theirs_spans = out_data.theirs_spans;
            line_ending = out_data.line_ending;
            dirty = false;
            loading = false;
            can_save = !file_level_only && !is_submodule_conflict && (document != null);

            update_base_state ();
            update_titles_and_badges ();
            document_loaded ();
            if (!file_level_only && !is_submodule_conflict && document != null) {
                buffer_loaded (document.render ());
            }

            // Load aligned base regions asynchronously without delaying window open
            if (!file_level_only && !is_submodule_conflict && entry != null && session.operations != null && document != null
                && document.region_count > 0) {
                var target_doc = document;
                try {
                    var bases = yield session.operations.backend.conflict_base_regions (
                        session.info, entry, cancel
                    );
                    if (!cancel.is_cancelled () && seq == load_seq && document == target_doc) {
                        document.apply_base_regions (bases);
                        update_base_state ();
                        base_regions_updated ();
                    }
                } catch (GLib.Error e) {
                    if (document == target_doc) {
                        update_base_state ();
                    }
                }
            }
        }

        private int last_changed_region = -1;

        private void on_document_region_changed (int region_index) {
            last_changed_region = region_index;
        }

        private void on_document_changed () {
            if (document != null) {
                working_lines = document.build_working_lines ();
                dirty = true;
            }
            update_titles_and_badges ();
            if (last_changed_region >= 0) {
                int r = last_changed_region;
                last_changed_region = -1;
                region_replaced (r);
            } else {
                regions_updated ();
            }
        }

        public void take_region (int region_index, ConflictChoice choice) {
            if (document == null || file_level_only) {
                return;
            }
            document.resolve_region (region_index, choice);
        }

        public bool undo_region () {
            if (document == null || file_level_only) {
                return false;
            }
            return document.undo ();
        }

        public bool redo_region () {
            if (document == null || file_level_only) {
                return false;
            }
            return document.redo ();
        }

        public int region_for_line (int line) {
            if (document == null) {
                return -1;
            }
            int idx = document.region_at_line (line);
            if (idx < 0 && document.region_count > 0) {
                // Fall back to nearest next/first unresolved region if cursor is outside regions.
                int next_l = document.next_conflict (line - 1);
                if (next_l >= 0) {
                    idx = document.region_at_line (next_l);
                } else {
                    idx = 0;
                }
            }
            return idx;
        }

        public void mark_region_edited_from_buffer (int region_index, Gee.List<string> lines) {
            if (document == null || file_level_only) {
                return;
            }
            document.mark_region_edited_silently (region_index, lines);
            dirty = true;
            update_titles_and_badges ();
            region_edited ();
        }

        public void mark_line_edited (int line_index, string new_line_text) {
            if (document == null || file_level_only) {
                return;
            }
            int reg_idx = document.region_at_line (line_index);
            if (reg_idx < 0) {
                return;
            }
            var reg = document.regions.get (reg_idx);
            if (reg.choice != ConflictChoice.EDITED) {
                var sp = document.get_working_spans ().get (reg_idx);
                var current_text = new Gee.ArrayList<string> ();
                string buf_txt = (text_provider_box != null) ? (text_provider_box.provider () ?? "") : "";
                string[] split = buf_txt.split ("\n");
                for (int i = sp.start_line; i < sp.end_line && i < split.length; i++) {
                    current_text.add (i == line_index ? new_line_text : split[i]);
                }
                mark_region_edited_from_buffer (reg_idx, current_text);
            }
        }

        public async bool save (bool force_overwrite = false) {
            if (current_path == "" || file_level_only) {
                return false;
            }
            string text = current_merged_text ();
            var bytes = new GLib.Bytes (text.data);

            var parsed = ConflictRegionParser.parse_bytes (bytes, document != null ? document.marker_size : 7);
            WorktreeSnapshot? expected = loaded_snapshot;
            if (force_overwrite || expected == null) {
                try {
                    expected = yield writer.read (session.info, current_path);
                } catch (GLib.Error e) {
                    save_failed ("Save Failed", e.message);
                    return false;
                }
            }
            try {
                loaded_snapshot = yield writer.write (session.info, current_path, bytes, expected);
            } catch (GLib.IOError.WRONG_ETAG e) {
                disk_conflict_detected (current_path);
                return false;
            } catch (GLib.Error e) {
                save_failed ("Save Failed", e.message);
                return false;
            }

            dirty = false;
            buffer_saved (text);

            // Stage only if no conflict markers remain and markers are well-formed.
            if (parsed.conflict_count == 0 && !parsed.malformed && session.operations != null) {
                var list = new Gee.ArrayList<string> ();
                list.add (current_path);
                var outcome = yield session.operations.stage (list);
                if (outcome.ok) {
                    yield advance_after_resolved ();
                }
            } else {
                update_titles_and_badges ();
            }
            return true;
        }

        private async void populate_submodule_conflict_state (
            SubmoduleConflictState st,
            GLib.Cancellable? cancel
        ) {
            try {
                if (st.base_oid != null) {
                    var blist = yield session.backend.submodule_commit_log (
                        session.info, st.sub_path, null, st.base_oid, 1, cancel
                    );
                    if (blist.size > 0) {
                        st.base_commit = blist.get (0);
                    }
                }
                if (cancel != null && cancel.is_cancelled ()) return;

                if (st.ours_oid != null) {
                    var olist = yield session.backend.submodule_commit_log (
                        session.info, st.sub_path, null, st.ours_oid, 1, cancel
                    );
                    if (olist.size > 0) {
                        st.ours_commit = olist.get (0);
                    }
                }
                if (cancel != null && cancel.is_cancelled ()) return;

                if (st.theirs_oid != null) {
                    var tlist = yield session.backend.submodule_commit_log (
                        session.info, st.sub_path, null, st.theirs_oid, 1, cancel
                    );
                    if (tlist.size > 0) {
                        st.theirs_commit = tlist.get (0);
                    }
                }
                if (cancel != null && cancel.is_cancelled ()) return;

                if (st.ours_oid != null && st.theirs_oid != null) {
                    if (Oid.equal ((Oid) st.ours_oid, (Oid) st.theirs_oid)) {
                        st.contains_hint = _("Current and Incoming point to the same commit.");
                    } else if (st.ours_commit != null && st.theirs_commit != null) {
                        var in_check = yield session.backend.submodule_commit_log (
                            session.info, st.sub_path, st.theirs_oid, st.ours_oid, 1, cancel
                        );
                        var cur_check = yield session.backend.submodule_commit_log (
                            session.info, st.sub_path, st.ours_oid, st.theirs_oid, 1, cancel
                        );
                        st.current_in_incoming = (in_check.size == 0);
                        st.incoming_in_current = (cur_check.size == 0);
                        if (st.current_in_incoming) {
                            st.contains_hint = _("Incoming contains Current — choosing Incoming fast-forwards cleanly.");
                        } else if (st.incoming_in_current) {
                            st.contains_hint = _("Current already contains Incoming.");
                        } else {
                            st.contains_hint = _("Current and Incoming diverged — neither commit is an ancestor of the other.");
                        }
                    } else {
                        st.contains_hint = _("One or both commits are not present in the local submodule clone yet.");
                    }
                } else if (st.ours_oid == null && st.theirs_oid != null) {
                    st.contains_hint = _("Submodule was removed in Current and modified in Incoming.");
                } else if (st.ours_oid != null && st.theirs_oid == null) {
                    st.contains_hint = _("Submodule was modified in Current and removed in Incoming.");
                }

                var recent = yield session.backend.submodule_recent_commits (
                    session.info, st.sub_path, 50, cancel
                );
                st.recent_commits.add_all (recent);
            } catch (GLib.Error e) {
                GLib.debug ("submodule conflict details unavailable for %s: %s", st.sub_path, e.message);
            }
        }

        public async OpOutcome? resolve_submodule_commit (Oid oid, bool checkout_in_submodule) {
            if (current_path == "" || session.operations == null) {
                return null;
            }
            string resolved_path = current_path;
            var outcome = yield session.operations.resolve_submodule_conflict (
                resolved_path, oid, false
            );
            if (outcome != null && outcome.ok) {
                dirty = false;
                yield advance_after_resolved ();
                if (checkout_in_submodule) {
                    var req = new SubmoduleUpdateRequest () {
                        paths = { resolved_path },
                        init = false,
                        recursive = true,
                        mode = SubmoduleUpdateMode.RECORDED
                    };
                    var co_out = yield session.operations.submodule_init_update (req);
                    if (!co_out.ok) {
                        string err_msg = co_out.error != null ? co_out.error.message : _("checkout failed");
                        status_text = _("Conflict resolved in parent index, but submodule checkout failed: %s").printf (err_msg);
                    }
                }
            }
            return outcome;
        }

        public async void resolve_file_level (ConflictResolutionKind kind) {
            if (current_path == "" || session.operations == null) {
                return;
            }
            GLib.Bytes? content = (kind == ConflictResolutionKind.CONTENT) ? loaded_base_bytes : null;
            var res = new ConflictResolution (kind, content);
            var outcome = yield session.operations.resolve_conflict (current_path, res);
            if (outcome != null && outcome.ok) {
                dirty = false;
                yield advance_after_resolved ();
            }
        }

        public async void restart_merge () {
            if (current_path == "" || session.operations == null) {
                return;
            }
            var outcome = yield session.operations.restore_conflict (current_path);
            if (outcome != null && outcome.ok) {
                dirty = false;
                yield load_file (current_path);
            }
        }

        public async void continue_operation () {
            if (session.operations == null) {
                return;
            }
            yield session.operations.continue_operation ();
        }

        private async void advance_after_resolved () {
            string finished_path = current_path;
            rebuild_conflicted_list ();
            string? next_path = null;
            foreach (string p in conflicted_files) {
                if (p != finished_path) {
                    next_path = p;
                    break;
                }
            }
            if (next_path != null) {
                yield load_file (next_path);
            } else {
                update_empty_state ();
            }
        }

        private void check_all_resolved_prompt () {
            var op = session.operation;
            if (conflicted_files.size == 0 && op.kind != RepoState.CLEAN) {
                all_conflicts_resolved = true;
                can_continue_operation = op.can_continue;
                string op_word = op.kind == RepoState.REBASING || op.kind == RepoState.REBASE_INTERACTIVE
                    ? "rebase"
                    : (op.kind == RepoState.CHERRY_PICKING
                        ? "cherry-pick"
                        : (op.kind == RepoState.REVERTING ? "revert" : "merge"));
                all_resolved_prompt = "All conflicts resolved — %s".printf (
                    op.can_continue ? "Continue the %s?".printf (op_word) : "Ready to commit the %s.".printf (op_word)
                );
            } else {
                all_conflicts_resolved = false;
                can_continue_operation = false;
                all_resolved_prompt = "";
            }
        }

        private void update_base_state () {
            if (document == null || file_level_only) {
                base_available = false;
                base_tooltip = _("Base changes unavailable for file-level conflicts");
                return;
            }
            base_available = document.base_available;
            base_tooltip = base_available
                ? _("Show or hide changes from common base")
                : (document.base_unavailable_reason ?? "Base text is unavailable for this file");
        }

        private void update_titles_and_badges () {
            var op = session.operation;
            bool is_rebase = (op.kind == RepoState.REBASING || op.kind == RepoState.REBASE_INTERACTIVE);
            bool is_cherry = (op.kind == RepoState.CHERRY_PICKING);
            bool is_revert = (op.kind == RepoState.REVERTING);
            string head_short = (session.head != null && session.head.oid != null)
                ? session.head.oid.short_hex ()
                : "HEAD";
            string head_name = (session.head != null && !session.head.detached && session.head.branch != null)
                ? session.head.branch
                : head_short;
            if (is_rebase) {
                string onto_lbl = (op.onto_oid != null)
                    ? ((op.head_name != null && op.head_name != "")
                        ? _("onto %s @ %s").printf (head_name, op.onto_oid.short_hex ())
                        : _("onto %s").printf (op.onto_oid.short_hex ()))
                    : _("onto %s").printf (head_name);
                ours_title = _("Current (%s)").printf (onto_lbl);
                theirs_title = op.stopped_oid != null
                    ? _("Incoming (commit %s)").printf (op.stopped_oid.short_hex ())
                    : _("Incoming (rebased commit)");
            } else if (is_cherry) {
                ours_title = _("Current (HEAD)");
                theirs_title = op.stopped_oid != null
                    ? _("Incoming (%s)").printf (op.stopped_oid.short_hex ())
                    : _("Incoming");
            } else if (is_revert) {
                ours_title = _("Current (HEAD)");
                theirs_title = op.stopped_oid != null
                    ? _("Reverting (%s)").printf (op.stopped_oid.short_hex ())
                    : _("Reverting");
            } else {
                ours_title = _("Current (%s)").printf (head_name);
                theirs_title = (op.merge_source != null && op.merge_source != "")
                    ? _("Incoming (%s)").printf (op.merge_source)
                    : _("Incoming");
            }

            string base_title = current_path != ""
                ? _("[%s] - Conflict Solver").printf (current_path)
                : _("Conflict Solver");
            window_title = EditBufferState.format_title (base_title, dirty);

            if (document != null && !file_level_only) {
                int unres = document.unresolved_count;
                int total = document.region_count;
                conflict_badge_text = unres == 1 ? "1 Conflict" : "%d Conflicts".printf (unres);
                string eol_desc = line_ending == "\r\n" ? "CRLF" : "Unix (LF)";
                if (document.has_mixed_line_endings) {
                    eol_desc += " (mixed EOL)";
                }
                summary_text = "%s · %s · %s · %s".printf (
                    current_path,
                    ngettext ("%d conflict", "%d conflicts", (ulong) unres).printf (unres),
                    ngettext ("%d change", "%d changes", (ulong) total).printf (total),
                    eol_desc
                );
            } else if (file_level_only && current_path != "") {
                conflict_badge_text = _("File Conflict");
                summary_text = _("%s · File-level conflict").printf (current_path);
            } else if (is_submodule_conflict && current_path != "") {
                conflict_badge_text = _("Submodule Conflict");
                summary_text = _("%s · Submodule pointer conflict").printf (current_path);
            } else {
                conflict_badge_text = _("0 Conflicts");
                summary_text = all_conflicts_resolved ? _("All conflicts resolved") : _("No conflict loaded");
            }
            can_undo = document != null && document.can_undo;
            can_redo = document != null && document.can_redo;
            can_save = !file_level_only && !is_submodule_conflict && current_path != "" && !loading;
            status_text = loading ? _("Loading…") : (dirty ? _("Modified") : _("Ready"));
        }

        private static string format_side_desc (IndexStageEntry? stage, GLib.Bytes? bytes, string side) {
            if (stage == null && (bytes == null || bytes.get_size () == 0)) {
                return "%s: absent / deleted".printf (side);
            }
            uint64 sz = bytes != null ? (uint64) bytes.get_size () : 0;
            string mode = stage != null ? stage.mode : "100644";
            string oid_s = stage != null ? stage.oid.short_hex () : "";
            return "%s: mode %s, %".printf (side, mode) + uint64.FORMAT.printf (sz) + " bytes%s".printf (
                oid_s != "" ? " (%s)".printf (oid_s) : ""
            );
        }
    }
}
