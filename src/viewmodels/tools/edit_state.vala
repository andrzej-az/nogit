namespace NoGit.ViewModels {

    public delegate string? EditTextProvider ();

    internal class EditTextProviderBox : GLib.Object {
        public EditTextProvider provider;

        public EditTextProviderBox (owned EditTextProvider provider) {
            this.provider = (owned) provider;
        }
    }

    /**
     * Implemented by tool view models that can hold unsaved editor buffer modifications
     * so close confirmation prompts can share one UI handler.
     */
    public interface DirtyClosable : GLib.Object {
        public abstract bool is_dirty ();
        public abstract string dirty_target_name ();
        public abstract void discard_edits ();
    }

    /**
     * Contract between plain-text tool view models and {@link NoGit.UI.EditorHelpers} so
     * keystrokes only flip a dirty bit (O(1)) while full buffer text is read only on save.
     */
    public interface EditableBufferModel : GLib.Object {
        public signal void buffer_loaded (string text);
        public signal void buffer_saved (string text);
        public abstract void set_buffer_text_provider (owned EditTextProvider? provider);
        public abstract void set_buffer_dirty (bool is_dirty);
    }

    /**
     * Shared plain-text edit buffer state for Index Editor and Compare Editor.
     */
    public class EditBufferState : GLib.Object {
        public string loaded_text { get; private set; default = ""; }
        public string text { get; private set; default = ""; }
        public bool editing { get; private set; default = false; }
        public bool dirty { get; private set; default = false; }
        public bool saving { get; set; default = false; }

        public void begin_with (string content) {
            loaded_text = content;
            text = content;
            dirty = false;
            editing = true;
        }

        public void mark_saved (string content) {
            loaded_text = content;
            text = content;
            dirty = false;
        }

        public void end_editing () {
            editing = false;
            dirty = false;
            saving = false;
            loaded_text = "";
            text = "";
        }

        public bool update_text (string new_text) {
            if (!editing || text == new_text) {
                return false;
            }
            text = new_text;
            dirty = (new_text != loaded_text);
            return true;
        }

        public bool mark_dirty (bool is_dirty) {
            if (!editing || dirty == is_dirty) {
                return false;
            }
            dirty = is_dirty;
            return true;
        }

        public static string format_title (string base_title, bool is_dirty) {
            return is_dirty ? "• " + base_title : base_title;
        }

        public static bool is_binary_data (uint8[] data) {
            int check_len = int.min (data.length, 8000);
            for (int i = 0; i < check_len; i++) {
                if (data[i] == 0) {
                    return true;
                }
            }
            return false;
        }

        /**
         * Validates that raw bytes are valid UTF-8 and decodes them losslessly. Returns false if
         * invalid bytes are present so callers refuse editing instead of corrupting non-UTF-8 data.
         */
        public static bool decode_utf8 (uint8[] data, out string? decoded) {
            if (data.length == 0) {
                decoded = "";
                return true;
            }
            if (!((string) data).validate ((ssize_t) data.length)) {
                decoded = null;
                return false;
            }
            decoded = ((string) data).make_valid ((ssize_t) data.length);
            return true;
        }
    }
}
