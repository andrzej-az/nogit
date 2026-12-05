namespace NoGit.UI {

    /**
     * Mirrors a ViewModel GLib.ListStore into a Gtk.ListBox's own model, feeding large lists
     * incrementally in small idle chunks so GTK never builds or lays out hundreds of ListBoxRows
     * in one main-loop frame. Small updates (<= chunk_size) apply synchronously.
     */
    internal class ChunkedListMirror : GLib.Object {
        public const uint DEFAULT_CHUNK_ROWS = 16;
        public const uint DEFAULT_MAX_ROWS = 200;

        public delegate void RangeAppliedFunc (uint start, uint end);
        public delegate void SyncWrapFunc (bool active);

        public GLib.ListStore ui_model { get; private set; }

        private WeakObjectRef src_ref;
        private WeakObjectRef list_ref;
        private uint chunk_rows;
        private uint max_rows;
        private RangeAppliedFunc? on_range;
        private SyncWrapFunc? on_sync;
        private uint idle_id = 0;
        private uint next_idx = 0;
        private ulong changed_id = 0;

        public ChunkedListMirror (
            GLib.ListStore source,
            Gtk.ListBox list,
            GLib.Type item_type,
            uint chunk_rows = DEFAULT_CHUNK_ROWS,
            uint max_rows = DEFAULT_MAX_ROWS,
            owned RangeAppliedFunc? on_range = null,
            owned SyncWrapFunc? on_sync = null
        ) {
            ui_model = new GLib.ListStore (item_type);
            this.src_ref = new WeakObjectRef (source);
            this.list_ref = new WeakObjectRef (list);
            this.chunk_rows = chunk_rows > 0 ? chunk_rows : DEFAULT_CHUNK_ROWS;
            this.max_rows = max_rows;
            this.on_range = (owned) on_range;
            this.on_sync = (owned) on_sync;

            changed_id = source.items_changed.connect ((pos, removed, added) => {
                on_source_reset ();
            });
            var self_ref = new WeakObjectRef (this);
            list.destroy.connect (() => {
                var m = self_ref.get_obj () as ChunkedListMirror;
                if (m != null) {
                    m.cleanup ();
                }
            });
            on_source_reset ();
        }

        public void cleanup () {
            cancel_idle ();
            var src = src_ref.get_obj () as GLib.ListStore;
            if (src != null && changed_id != 0) {
                src.disconnect (changed_id);
            }
            changed_id = 0;
        }

        private void cancel_idle () {
            if (idle_id != 0) {
                GLib.Source.remove (idle_id);
                idle_id = 0;
            }
        }

        private uint capped_total (GLib.ListStore src) {
            uint total = src.get_n_items ();
            return (max_rows > 0 && total > max_rows) ? max_rows : total;
        }

        private void on_source_reset () {
            cancel_idle ();
            var src = src_ref.get_obj () as GLib.ListStore;
            if (src == null) {
                return;
            }
            uint total = capped_total (src);
            uint initial = uint.min (total, chunk_rows);
            var batch = new GLib.Object[initial];
            for (uint i = 0; i < initial; i++) {
                batch[i] = src.get_item (i);
            }
            if (on_sync != null) {
                on_sync (true);
            }
            ui_model.splice (0, ui_model.get_n_items (), batch);
            if (on_range != null && initial > 0) {
                on_range (0, initial);
            }
            if (on_sync != null) {
                on_sync (false);
            }
            next_idx = initial;
            if (initial < total) {
                var self_ref = new WeakObjectRef (this);
                idle_id = GLib.Idle.add (() => {
                    var m = self_ref.get_obj () as ChunkedListMirror;
                    if (m == null) {
                        return GLib.Source.REMOVE;
                    }
                    return m.pump_next_chunk ();
                });
            }
        }

        private bool pump_next_chunk () {
            var src = src_ref.get_obj () as GLib.ListStore;
            var lb = list_ref.get_obj () as Gtk.ListBox;
            if (src == null || lb == null) {
                idle_id = 0;
                return GLib.Source.REMOVE;
            }
            uint total = capped_total (src);
            if (next_idx >= total) {
                idle_id = 0;
                return GLib.Source.REMOVE;
            }
            uint start = next_idx;
            uint end = uint.min (total, start + chunk_rows);
            uint count = end - start;
            var batch = new GLib.Object[count];
            for (uint i = 0; i < count; i++) {
                batch[i] = src.get_item (start + i);
            }
            if (on_sync != null) {
                on_sync (true);
            }
            ui_model.splice (ui_model.get_n_items (), 0, batch);
            if (on_range != null) {
                on_range (start, end);
            }
            if (on_sync != null) {
                on_sync (false);
            }
            next_idx = end;
            if (next_idx >= total) {
                idle_id = 0;
                return GLib.Source.REMOVE;
            }
            return GLib.Source.CONTINUE;
        }
    }
}
