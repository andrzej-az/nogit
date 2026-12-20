using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * In-place editing of the working-tree side of a Changes panel (Index vs. Working Tree, or an
     * untracked file). The file being edited is pinned when editing starts: if the panel moves to
     * another file meanwhile, clean edits just stop and unsaved ones raise
     * {@link switched_while_dirty} so the view can ask to save or discard them.
     *
     * Saves go through {@link WorktreeWriter} with the snapshot read at start, so a file changed
     * on disk in the meantime is refused instead of overwritten.
     */
    public class WorktreeEditViewModel : RepositoryViewModel, EditableBufferModel, DirtyClosable {
        public SettingsService settings { get; construct; }
        public ChangesPanelViewModel changes { get; construct; }

        public bool can_edit { get; private set; default = false; }
        public bool editing { get; private set; default = false; }
        public bool dirty { get; private set; default = false; }
        public bool can_save { get; private set; default = false; }
        public bool saving { get; private set; default = false; }
        public string editable_text { get; set; default = ""; }
        public string? save_error { get; private set; default = null; }
        /** Repository-relative path of the file being edited ("" when not editing). */
        public string edit_path { get; private set; default = ""; }

        public signal void save_failed (string title, string message);
        /** The panel moved to another file while `path` has unsaved edits. */
        public signal void switched_while_dirty (string path);

        private EditBufferState edit_state = new EditBufferState ();
        private EditTextProviderBox? text_provider_box = null;
        private WorktreeWriter writer;
        private WorktreeSnapshot? loaded_snapshot = null;
        private bool internal_text_sync = false;
        private bool switch_pending = false;
        private ulong text_sig = 0;
        private ulong path_sig = 0;

        public WorktreeEditViewModel (RepositorySession session, SettingsService settings,
                                      ChangesPanelViewModel changes) {
            Object (session: session, settings: settings, changes: changes);
            writer = session.worktree_writer ?? new GioWorktreeWriter ();
            text_sig = notify["editable-text"].connect (on_editable_text_changed);
            path_sig = changes.notify["worktree-path"].connect (on_worktree_path_changed);
            update_edit_props ();
        }

        public override void dispose_vm () {
            if (text_sig != 0) {
                disconnect (text_sig);
                text_sig = 0;
            }
            if (path_sig != 0) {
                changes.disconnect (path_sig);
                path_sig = 0;
            }
            changes.patching_locked = false;
            base.dispose_vm ();
        }

        // ---- DirtyClosable / EditableBufferModel ------------------------------------------------

        public bool is_dirty () {
            return dirty;
        }

        public string dirty_target_name () {
            return edit_path != "" ? GLib.Path.get_basename (edit_path) : "file";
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

        private void on_editable_text_changed () {
            if (internal_text_sync) {
                return;
            }
            if (edit_state.update_text (editable_text)) {
                save_error = null;
                update_edit_props ();
            }
        }

        // ---- State -------------------------------------------------------------------------------

        private void on_worktree_path_changed () {
            if (editing && changes.worktree_path != edit_path) {
                if (!dirty) {
                    stop_editing ();
                } else if (!switch_pending) {
                    switch_pending = true;
                    switched_while_dirty (edit_path);
                }
                return;
            }
            update_edit_props ();
        }

        private void update_edit_props () {
            editing = edit_state.editing;
            dirty = edit_state.dirty;
            saving = edit_state.saving;
            can_edit = editing || changes.worktree_path != null;
            can_save = editing && dirty && !saving;
            if (changes.patching_locked != editing) {
                changes.patching_locked = editing;
            }
        }

        /** Loads the working-tree file shown on the right side into the editor. */
        public async bool begin_edit () {
            if (editing) {
                return true;
            }
            string? path = changes.worktree_path;
            if (path == null) {
                return false;
            }
            save_error = null;
            try {
                var ft = yield writer.file_type (session.info, path, null);
                if (ft != GLib.FileType.REGULAR) {
                    save_error = ft == GLib.FileType.SYMBOLIC_LINK
                        ? _("Symbolic links cannot be edited.")
                        : _("Only regular files can be edited.");
                    save_failed (_("Cannot Edit File"), save_error);
                    return false;
                }
                int64 size = yield session.backend.object_size (
                    session.info, new BlobSpec (BlobKind.WORKTREE, path), null
                );
                if (size > 0) {
                    var dec = LargeFileGuard.evaluate_file ((uint64) size, 0, false, true, "file", false);
                    if (dec.over_hard_limit) {
                        save_error = dec.notice_text;
                        save_failed (_("File Too Large to Edit"), save_error);
                        return false;
                    }
                }
            } catch (GLib.Error e) {
                // The read below reports anything that really prevents editing.
            }
            if (changes.worktree_path != path) {
                return false;   // the panel moved on while the file was probed
            }
            try {
                var snap = yield writer.read (session.info, path, settings.max_diff_bytes, null);
                unowned uint8[] raw = snap.bytes.get_data ();
                if (EditBufferState.is_binary_data (raw)) {
                    save_error = _("Binary file cannot be edited.");
                    save_failed (_("Cannot Edit File"), save_error);
                    return false;
                }
                string? text;
                if (!EditBufferState.decode_utf8 (raw, out text) || text == null) {
                    save_error = _("Only UTF-8 text files can be edited");
                    save_failed (_("Cannot Edit File"), save_error);
                    return false;
                }
                if (changes.worktree_path != path) {
                    return false;
                }
                if (changes.unified) {
                    changes.unified = false;
                }
                loaded_snapshot = snap;
                edit_path = path;
                switch_pending = false;
                edit_state.begin_with (text);
                set_editable_text_internal (text);
                update_edit_props ();
                buffer_loaded (text);
                return true;
            } catch (GLib.Error e) {
                save_error = e.message;
                save_failed (_("Cannot Open File for Editing"), e.message);
                return false;
            }
        }

        /** Leaves edit mode, dropping unsaved edits, and shows the diff again. */
        public void stop_editing () {
            bool was_editing = edit_state.editing;
            edit_state.end_editing ();
            set_editable_text_internal ("");
            save_error = null;
            loaded_snapshot = null;
            edit_path = "";
            switch_pending = false;
            update_edit_props ();
            if (was_editing) {
                changes.reload.begin ();
            }
        }

        /** Writes the buffer to the working tree; editing goes on with the saved text. */
        public async bool save () {
            if (!can_save || loaded_snapshot == null || edit_path == "") {
                return false;
            }
            edit_state.saving = true;
            save_error = null;
            update_edit_props ();

            string snapshot = current_buffer_text ();
            var new_bytes = new GLib.Bytes (snapshot.data);
            try {
                loaded_snapshot = yield writer.write (session.info, edit_path, new_bytes, loaded_snapshot, null);
            } catch (GLib.IOError.WRONG_ETAG e) {
                save_error = e.message;
                edit_state.saving = false;
                update_edit_props ();
                save_failed (_("File Modified on Disk"), save_error);
                return false;
            } catch (GLib.Error e) {
                save_error = e.message;
                edit_state.saving = false;
                update_edit_props ();
                save_failed (_("Save Failed"), e.message);
                return false;
            }

            // `saving` stays on until the status and the diff are reloaded, so a second save
            // cannot start meanwhile and callers can wait for the whole save to finish.
            edit_state.mark_saved (snapshot);
            set_editable_text_internal (snapshot);
            buffer_saved (snapshot);
            update_edit_props ();
            yield session.refresh_now (RefreshScope.STATUS);
            if (!lifetime.is_cancelled ()) {
                yield changes.reload ();
            }
            edit_state.saving = false;
            if (!lifetime.is_cancelled ()) {
                update_edit_props ();
            }
            return true;
        }

        /** Answer to {@link switched_while_dirty}: save (or drop) the edits, then leave edit mode. */
        public async bool finish_switch (bool keep) {
            if (!editing) {
                return true;
            }
            if (keep && !(yield save ())) {
                switch_pending = false;
                return false;
            }
            stop_editing ();
            return true;
        }
    }
}
