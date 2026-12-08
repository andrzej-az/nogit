using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Compare editor: a commit's file against its first parent, or a working-tree file against
     * HEAD. Supports toggling the right pane into editable mode for regular working-tree files
     * and saving safely with mtime/etag conflict detection via {@link WorktreeWriter} (Stage 5.5).
     */
    public class CompareViewModel : RepositoryViewModel, EditableBufferModel, DirtyClosable {
        public SettingsService settings { get; construct; }
        public FileTarget? target { get; construct; }
        public ChangesPanelViewModel changes { get; private set; }
        public string window_title { get; private set; default = ""; }
        /** "HEAD: 1a2b3c4d" / "Parent of 1a2b3c4d". */
        public string left_title { get; private set; default = ""; }
        /** "Working Tree" / "Commit 1a2b3c4d". */
        public string right_title { get; private set; default = ""; }
        public string path_text { get; private set; default = ""; }
        /** "3 changes (+3 ~3)", "No changes". */
        public string summary_text { get; private set; default = ""; }
        /** "name · HEAD (1a2b3c4d) vs. Working Tree". */
        public string status_text { get; private set; default = ""; }

        public bool probing_file { get; private set; default = false; }
        public bool can_edit { get; private set; default = false; }
        public bool editing { get; private set; default = false; }
        public bool dirty { get; private set; default = false; }
        public bool can_save { get; private set; default = false; }
        public bool saving { get; private set; default = false; }
        public string editable_text { get; set; default = ""; }
        public string? save_error { get; private set; default = null; }
        public string right_note { get; private set; default = ""; }

        public signal void edit_content_loaded (string text);
        public signal void save_failed (string title, string message);

        private string base_title = "";
        private EditBufferState edit_state = new EditBufferState ();
        private EditTextProviderBox? text_provider_box = null;
        private WorktreeWriter writer;
        private WorktreeSnapshot? loaded_snapshot = null;
        private GLib.FileType worktree_type = GLib.FileType.UNKNOWN;
        private GLib.Cancellable? probe_cancel = null;
        private bool internal_text_sync = false;
        private ulong text_sig = 0;

        public CompareViewModel (RepositorySession session, SettingsService settings, FileTarget? target) {
            Object (session: session, settings: settings, target: target);
            base_title = _("Compare");
            window_title = base_title;
            right_note = _("Read-Only");
            writer = session.worktree_writer ?? new GioWorktreeWriter ();
            changes = new ChangesPanelViewModel (session, settings);
            changes.diff_changed.connect (on_diff_changed);
            text_sig = notify["editable-text"].connect (on_editable_text_changed);
            update_titles ();
            probe_file_type.begin ();
            update_edit_props ();
            changes.show_target (target);
        }

        public override void dispose_vm () {
            if (probe_cancel != null) {
                probe_cancel.cancel ();
                probe_cancel = null;
            }
            if (text_sig != 0) {
                disconnect (text_sig);
                text_sig = 0;
            }
            changes.diff_changed.disconnect (on_diff_changed);
            changes.dispose_vm ();
            base.dispose_vm ();
        }

        public bool is_dirty () {
            return dirty;
        }

        public string dirty_target_name () {
            return target != null ? target.path : "file";
        }

        public void discard_edits () {
            stop_editing ();
        }

        public void set_buffer_text_provider (owned EditTextProvider? provider) {
            text_provider_box = (provider == null) ? null : new EditTextProviderBox ((owned) provider);
        }

        public void set_buffer_dirty (bool is_dirty) {
            if (edit_state.mark_dirty (is_dirty)) {
                save_error = null;
                update_edit_props ();
            }
        }

        private string current_buffer_text () {
            if (text_provider_box != null) {
                return text_provider_box.provider () ?? "";
            }
            return editable_text;
        }

        private void set_editable_text_internal (string value) {
            internal_text_sync = true;
            editable_text = value;
            internal_text_sync = false;
        }

        protected override void on_head_changed () {
            update_titles ();
            probe_file_type.begin ();
            changes.show_target (target);
        }

        protected override void on_status_changed () {
            if (target != null && target.is_working_tree) {
                probe_file_type.begin ();
                changes.show_target (target);
            }
        }

        public GLib.File? worktree_file () {
            if (target == null || !target.is_working_tree || session.info.work_tree == null) {
                return null;
            }
            return session.info.work_tree.resolve_relative_path (target.path);
        }

        private async void probe_file_type () {
            if (probe_cancel != null) {
                probe_cancel.cancel ();
            }
            if (target == null || !target.is_working_tree) {
                worktree_type = GLib.FileType.UNKNOWN;
                probing_file = false;
                update_edit_props ();
                return;
            }
            var cancel = new GLib.Cancellable ();
            probe_cancel = cancel;
            probing_file = true;
            var ft = yield writer.file_type (session.info, target.path, cancel);
            if (cancel.is_cancelled () || probe_cancel != cancel) {
                return;
            }
            worktree_type = ft;
            probing_file = false;
            update_edit_props ();
        }

        private void on_editable_text_changed () {
            if (internal_text_sync) {
                return;
            }
            if (edit_state.update_text (editable_text)) {
                save_error = null;
                update_edit_props ();
            }
        }

        private void update_edit_props () {
            editing = edit_state.editing;
            dirty = edit_state.dirty;
            saving = edit_state.saving;
            bool is_regular = (worktree_type == GLib.FileType.REGULAR);
            can_edit = (target != null && target.is_working_tree && changes.notice == null && is_regular);
            can_save = (editing && dirty && !saving && target != null && target.is_working_tree);
            window_title = EditBufferState.format_title (base_title, dirty);
            if (target != null && target.is_working_tree && worktree_type == GLib.FileType.SYMBOLIC_LINK) {
                right_note = _("Symbolic link — read-only");
            } else if (target != null && target.is_working_tree && worktree_type == GLib.FileType.DIRECTORY) {
                right_note = _("Directory — read-only");
            } else if (!can_edit || !editing) {
                right_note = _("Read-Only");
            } else {
                right_note = dirty ? _("Modified") : _("Editing");
            }
        }

        public async bool begin_edit () {
            if (target == null || !target.is_working_tree) {
                return false;
            }
            if (worktree_type == GLib.FileType.SYMBOLIC_LINK) {
                save_error = "Symbolic links cannot be edited.";
                save_failed ("Cannot Edit File", save_error);
                return false;
            }
            if (changes.notice != null) {
                return false;
            }
            if (editing) {
                return true;
            }
            save_error = null;
            try {
                int64 wt_sz = yield session.backend.object_size (
                    session.info, new BlobSpec (BlobKind.WORKTREE, target.path), null
                );
                if (wt_sz > 0) {
                    var dec = LargeFileGuard.evaluate_file (
                        (uint64) wt_sz, 0, false, true, "file", false
                    );
                    if (dec.over_hard_limit) {
                        save_error = dec.notice_text;
                        save_failed ("File Too Large to Edit", save_error);
                        return false;
                    }
                }
            } catch (GLib.Error e) {
                // proceed to WorktreeWriter.read check
            }
            if (changes.unified) {
                changes.unified = false;
            }
            try {
                var snap = yield writer.read (session.info, target.path, settings.max_diff_bytes, null);
                unowned uint8[] raw = snap.bytes.get_data ();
                if (EditBufferState.is_binary_data (raw)) {
                    save_error = "Binary file cannot be edited.";
                    save_failed ("Cannot Edit File", save_error);
                    return false;
                }
                string? text;
                if (!EditBufferState.decode_utf8 (raw, out text) || text == null) {
                    save_error = "Only UTF-8 text files can be edited";
                    save_failed ("Cannot Edit File", save_error);
                    return false;
                }
                worktree_type = GLib.FileType.REGULAR;
                loaded_snapshot = snap;
                edit_state.begin_with (text);
                set_editable_text_internal (text);
                update_edit_props ();
                buffer_loaded (text);
                edit_content_loaded (text);
                return true;
            } catch (GLib.Error e) {
                save_error = e.message;
                yield probe_file_type ();
                save_failed ("Cannot Open File for Editing", e.message);
                return false;
            }
        }

        public void stop_editing () {
            bool was_editing = edit_state.editing || dirty;
            edit_state.end_editing ();
            set_editable_text_internal ("");
            save_error = null;
            loaded_snapshot = null;
            update_edit_props ();
            if (was_editing) {
                changes.show_target (target);
            }
        }

        public async bool save () {
            if (!can_save || target == null || !target.is_working_tree || loaded_snapshot == null) {
                return false;
            }
            edit_state.saving = true;
            save_error = null;
            update_edit_props ();

            string snapshot = current_buffer_text ();
            var new_bytes = new GLib.Bytes (snapshot.data);

            try {
                loaded_snapshot = yield writer.write (session.info, target.path, new_bytes, loaded_snapshot, null);
            } catch (GLib.IOError.WRONG_ETAG e) {
                save_error = e.message;
                edit_state.saving = false;
                update_edit_props ();
                save_failed ("File Modified on Disk", save_error);
                return false;
            } catch (GLib.Error e) {
                save_error = e.message;
                edit_state.saving = false;
                update_edit_props ();
                save_failed ("Save Failed", e.message);
                return false;
            }

            edit_state.saving = false;
            edit_state.mark_saved (snapshot);
            set_editable_text_internal (snapshot);
            buffer_saved (snapshot);
            update_edit_props ();
            yield session.refresh_now (RefreshScope.STATUS);
            if (target != null) {
                changes.show_target (target);
            }
            return true;
        }

        private void update_titles () {
            if (target == null) {
                base_title = _("Compare");
                left_title = "";
                right_title = "";
                path_text = "";
                status_text = _("No file selected");
                update_edit_props ();
                return;
            }
            base_title = _("Compare — %s").printf (target.name);
            path_text = target.path;
            if (target.commit != null) {
                string id = target.commit.short_hex ();
                left_title = _("Parent of %s").printf (id);
                right_title = _("Commit %s").printf (id);
                status_text = _("%s · %s^ vs. %s").printf (target.name, id, id);
            } else {
                string head = (session.head != null && session.head.oid != null) ? session.head.oid.short_hex () : "";
                left_title = target.untracked ? _("HEAD (not tracked)") : _("HEAD: %s").printf (head);
                right_title = _("Working Tree");
                status_text = _("%s · HEAD (%s) vs. Working Tree").printf (target.name, head);
            }
            update_edit_props ();
        }

        private void on_diff_changed () {
            int n = changes.blocks.size;
            if (changes.notice != null && n == 0) {
                summary_text = changes.notice;
            } else if (n == 0) {
                summary_text = _("No changes");
            } else {
                summary_text = "%d %s (%s)".printf (n, n == 1 ? "change" : "changes", changes.stats_text);
            }
            update_edit_props ();
        }
    }
}
