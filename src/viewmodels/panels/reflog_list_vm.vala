using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One reflog entry: "HEAD@{2}" and its message ("commit: Add shortcut overlay tooltips"). */
    public class ReflogRow : GLib.Object {
        public ReflogEntry entry { get; construct; }
        public string selector { owned get { return entry.selector; } }
        public string message { owned get { return entry.message; } }

        public ReflogRow (ReflogEntry entry) {
            Object (entry: entry);
        }
    }

    /** The most recent reflog entries; reloads when HEAD or refs change. Recyclable commits show in the graph. */
    public class ReflogListViewModel : RepositoryViewModel {
        public const int MAX_ENTRIES = 50;

        public string reflog_ref { get; set; default = "HEAD"; }
        public GLib.ListStore rows { get; private set; }
        public bool loading { get; private set; default = false; }

        private GLib.Cancellable? load_cancel = null;
        private uint reload_source = 0;

        public ReflogListViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            rows = new GLib.ListStore (typeof (ReflogRow));
            notify["reflog-ref"].connect (() => { schedule_reload (); });
            schedule_reload ();
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            if (reload_source != 0) {
                GLib.Source.remove (reload_source);
                reload_source = 0;
            }
            base.dispose_vm ();
        }

        protected override void on_head_changed () {
            schedule_reload ();
        }

        protected override void on_refs_changed () {
            schedule_reload ();
        }

        private void schedule_reload () {
            if (reload_source == 0) {
                reload_source = GLib.Idle.add_full (GLib.Priority.DEFAULT_IDLE + 16, on_reload_idle);
            }
        }

        private bool on_reload_idle () {
            reload_source = 0;
            reload.begin ();
            return GLib.Source.REMOVE;
        }

        public async void reload () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            loading = true;
            try {
                string target = reflog_ref.strip () != "" ? reflog_ref.strip () : "HEAD";
                var entries = yield session.backend.reflog (session.info, target, MAX_ENTRIES, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                var items = new GLib.Object[entries.size];
                for (int i = 0; i < entries.size; i++) {
                    items[i] = new ReflogRow (entries.get (i));
                }
                rows.splice (0, rows.get_n_items (), items);

                error_message = null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (cancel.is_cancelled ()) {
                    return;
                }
                // A repository without commits has no HEAD reflog yet: an empty list, not an error.
                rows.remove_all ();
            }
            loading = false;
        }
    }
}
