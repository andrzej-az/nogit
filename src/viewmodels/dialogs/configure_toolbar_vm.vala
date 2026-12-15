using Gee;

namespace NoGit.ViewModels {

    /**
     * One row in either the Available or Selected list of the Configure Toolbar dialog.
     * Rows are immutable snapshots regenerated on layout edits.
     */
    public class ToolbarListRow : GLib.Object {
        public string id { get; construct; }
        public string label { get; construct; }
        public string icon_name { get; construct; }
        public bool is_spacer { get; construct; }
        public bool is_separator { get; construct; }

        public ToolbarListRow (
            string id,
            string label,
            string icon_name,
            bool is_spacer,
            bool is_separator
        ) {
            Object (
                id: id,
                label: label,
                icon_name: icon_name,
                is_spacer: is_spacer,
                is_separator: is_separator
            );
        }
    }

    /**
     * GTK-free view-model for the Configure Toolbar dialog.
     * Holds a working copy of one toolbar's layout and the global show-text flag.
     */
    public class ConfigureToolbarViewModel : GLib.Object {
        public const string AVAIL_SEPARATOR_ID = "__avail_separator__";
        public const string AVAIL_SPACER_ID = "__avail_spacer__";

        public string toolbar_key { get; construct; }
        public string[] defaults { get; construct; }
        public bool show_text { get; set; }

        public GLib.ListStore available { get; private set; }
        public GLib.ListStore selected { get; private set; }

        private string[] _layout;

        public signal void changed ();

        public ConfigureToolbarViewModel (
            string toolbar_key,
            string[] defaults,
            string[] saved_layout,
            bool show_text
        ) {
            Object (toolbar_key: toolbar_key, defaults: defaults, show_text: show_text);
            _layout = ToolbarLayout.normalize (saved_layout, defaults);
            available = new GLib.ListStore (typeof (ToolbarListRow));
            selected = new GLib.ListStore (typeof (ToolbarListRow));
            rebuild_lists ();
        }

        public string[] layout () {
            return _layout;
        }

        public void add_from_available (uint available_index, int selected_index = -1) {
            var row = available.get_item (available_index) as ToolbarListRow;
            if (row == null) {
                return;
            }
            string id_to_add;
            if (row.id == AVAIL_SEPARATOR_ID) {
                id_to_add = ToolbarLayout.new_separator_id ();
            } else if (row.id == AVAIL_SPACER_ID) {
                id_to_add = ToolbarLayout.new_spacer_id ();
            } else {
                id_to_add = row.id;
            }
            _layout = ToolbarLayout.add (_layout, id_to_add, selected_index);
            rebuild_lists ();
            changed ();
        }

        public void remove_selected (uint index) {
            if (index >= _layout.length) {
                return;
            }
            _layout = ToolbarLayout.remove_at (_layout, (int) index);
            rebuild_lists ();
            changed ();
        }

        public void move_selected (uint from, uint to) {
            if (from >= _layout.length || to >= _layout.length || from == to) {
                return;
            }
            _layout = ToolbarLayout.move (_layout, (int) from, (int) to);
            rebuild_lists ();
            changed ();
        }

        public void reset_to_default () {
            _layout = ToolbarLayout.normalize ({}, defaults);
            show_text = true;
            rebuild_lists ();
            changed ();
        }

        public void rebuild_lists () {
            available.remove_all ();
            selected.remove_all ();

            var selected_ids = new Gee.HashSet<string> ();
            foreach (unowned string id in _layout) {
                if (ToolbarLayout.is_separator_id (id)) {
                    selected.append (new ToolbarListRow (id, "|", "", true, true));
                } else if (ToolbarLayout.is_spacer_id (id)) {
                    selected.append (new ToolbarListRow (id, "<->", "", true, false));
                } else {
                    var item = ToolbarCatalog.find (id);
                    if (item != null) {
                        selected_ids.add (id);
                        selected.append (new ToolbarListRow (
                            item.id, item.label, item.icon_name, false, false
                        ));
                    }
                }
            }

            foreach (var item in ToolbarCatalog.all ()) {
                if (!selected_ids.contains (item.id)) {
                    available.append (new ToolbarListRow (
                        item.id, item.label, item.icon_name, false, false
                    ));
                }
            }
            available.append (new ToolbarListRow (AVAIL_SEPARATOR_ID, "|", "", true, true));
            available.append (new ToolbarListRow (AVAIL_SPACER_ID, "<->", "", true, false));
        }
    }
}
