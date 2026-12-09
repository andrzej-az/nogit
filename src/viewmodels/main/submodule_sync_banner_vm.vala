using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Tracks passively out-of-sync submodules after switch, pull, merge, rebase, reset,
     * cherry-pick, stash pop, or external watcher changes, while ignoring submodules moved
     * intentionally inside the submodule by the user.
     */
    public class SubmoduleSyncBannerViewModel : RepositoryViewModel {
        public SettingsService settings { get; construct; }

        public bool visible { get; private set; default = false; }
        public string title { get; private set; default = ""; }
        public string detail { get; private set; default = ""; }
        public string action_label { get; private set; default = _("Update"); }
        public int count { get; private set; default = 0; }
        public int uninitialised_count { get; private set; default = 0; }
        public bool is_uninitialised_notice { get; private set; default = false; }
        public bool auto_updating { get; private set; default = false; }

        public signal void auto_update_requested (string[] paths);
        public signal void show_submodules_requested ();

        private class SessionSyncCoord : GLib.Object {
            public bool auto_updating = false;
            public Gee.HashSet<string> auto_prompted_keys = new Gee.HashSet<string> ();
        }
        private static Gee.HashMap<string, SessionSyncCoord>? session_coords = null;

        private static SessionSyncCoord coord_for (RepositorySession session) {
            if (session_coords == null) {
                session_coords = new Gee.HashMap<string, SessionSyncCoord> ();
            }
            string key = session.repo_key != "" ? session.repo_key : ((uint64) session).to_string ();
            var coord = session_coords.get (key);
            if (coord == null) {
                coord = new SessionSyncCoord ();
                session_coords.set (key, coord);
                string captured_key = key;
                session.notify["closed"].connect ((s, _ps) => {
                    var sess = s as RepositorySession;
                    if (sess != null && sess.closed && session_coords != null) {
                        session_coords.unset (captured_key);
                    }
                });
            }
            return coord;
        }

        private Gee.HashMap<string, string> prev_recorded = new Gee.HashMap<string, string> ();
        private Gee.HashMap<string, string> prev_head = new Gee.HashMap<string, string> ();
        /* Shared with the session: see RepositorySession.banner_ignores. */
        private Gee.HashSet<string> ignored_keys;
        private Gee.HashSet<string> self_edited_keys = new Gee.HashSet<string> ();
        private Gee.HashSet<string> ignored_uninit_paths;
        private Gee.ArrayList<SubmoduleInfo> active_out_of_sync = new Gee.ArrayList<SubmoduleInfo> ();
        private Gee.ArrayList<SubmoduleInfo> active_uninitialised = new Gee.ArrayList<SubmoduleInfo> ();
        private string? last_parent_head = null;

        public SubmoduleSyncBannerViewModel (RepositorySession session, SettingsService settings) {
            Object (session: session, settings: settings);
        }

        construct {
            ignored_keys = session.banner_ignores.keys;
            ignored_uninit_paths = session.banner_ignores.uninit_paths;
            last_parent_head = parent_head_hex ();
            settings.changed.connect (on_settings_changed);
            session.submodules_changed.connect (on_submodules_changed);
            session.refreshed.connect (on_session_refreshed);
            recompute (false);
        }

        public override void dispose_vm () {
            settings.changed.disconnect (on_settings_changed);
            session.submodules_changed.disconnect (on_submodules_changed);
            session.refreshed.disconnect (on_session_refreshed);
            base.dispose_vm ();
        }

        private string? parent_head_hex () {
            if (session.head == null || session.head.oid == null) {
                return null;
            }
            return ((Oid) session.head.oid).hex;
        }

        private void on_settings_changed (string key) {
            if (key == "submodule-auto-update") {
                recompute (false);
            }
        }

        protected override void on_head_changed () {
            recompute (true);
        }

        private void on_submodules_changed () {
            recompute (true);
        }

        private void on_session_refreshed (RefreshScope scope) {
            if ((scope & (RefreshScope.SUBMODULES | RefreshScope.HEAD | RefreshScope.STATUS)) != 0) {
                recompute (true);
            }
        }

        public string[] out_of_sync_paths () {
            string[] arr = new string[active_out_of_sync.size];
            for (int i = 0; i < active_out_of_sync.size; i++) {
                arr[i] = active_out_of_sync.get (i).path;
            }
            return arr;
        }

        public string[] uninitialised_paths () {
            string[] arr = new string[active_uninitialised.size];
            for (int i = 0; i < active_uninitialised.size; i++) {
                arr[i] = active_uninitialised.get (i).path;
            }
            return arr;
        }

        public void ignore_current () {
            if (is_uninitialised_notice) {
                foreach (var sm in active_uninitialised) {
                    ignored_uninit_paths.add (sm.path);
                }
            } else {
                foreach (var sm in active_out_of_sync) {
                    string rec_hex = sm.recorded_oid != null ? ((Oid) sm.recorded_oid).hex : "";
                    ignored_keys.add ("%s=%s".printf (sm.path, rec_hex));
                }
            }
            recompute (false);
        }

        public void request_show () {
            show_submodules_requested ();
        }

        public void mark_auto_update_finished () {
            coord_for (session).auto_updating = false;
            auto_updating = false;
            recompute (false);
        }

        private void recompute (bool allow_auto_trigger) {
            var coord = coord_for (session);
            string? cur_parent_head = parent_head_hex ();
            bool parent_head_moved = (last_parent_head != null && cur_parent_head != null && last_parent_head != cur_parent_head);
            if (cur_parent_head != null) {
                last_parent_head = cur_parent_head;
            }

            var staged_paths = new Gee.HashSet<string> ();
            if (session.status != null) {
                foreach (var e in session.status.entries) {
                    if (e.staged) {
                        staged_paths.add (e.path);
                    }
                }
            }

            active_out_of_sync.clear ();
            active_uninitialised.clear ();
            var current_uninit_set = new Gee.HashSet<string> ();
            if (session.submodules != null) {
                foreach (var sm in session.submodules) {
                    if (sm.parent_key == "" && sm.state == SubmoduleState.UNINITIALIZED) {
                        current_uninit_set.add (sm.path);
                        if (!ignored_uninit_paths.contains (sm.path)) {
                            active_uninitialised.add (sm);
                        }
                    }
                }
            }
            // Clear ignored paths that are no longer uninitialised so future deinit re-prompts.
            var uninit_to_drop = new Gee.ArrayList<string> ();
            foreach (string p in ignored_uninit_paths) {
                if (!current_uninit_set.contains (p)) {
                    uninit_to_drop.add (p);
                }
            }
            foreach (string p in uninit_to_drop) {
                ignored_uninit_paths.remove (p);
            }

            var all_subs = new Gee.ArrayList<SubmoduleInfo> ();
            if (session.submodules != null) {
                foreach (var sm in session.submodules) {
                    sm.collect_recursive (all_subs);
                }
            }

            bool any_pointer_changed = parent_head_moved;
            foreach (var sm in all_subs) {
                string rec_hex = sm.recorded_oid != null ? ((Oid) sm.recorded_oid).hex : "";
                string head_hex = sm.head_oid != null ? ((Oid) sm.head_oid).hex : "";
                string key = "%s=%s".printf (sm.path, rec_hex);

                string? old_rec = prev_recorded.get (sm.path);
                string? old_head = prev_head.get (sm.path);
                bool rec_changed = (old_rec != null && old_rec != rec_hex);
                if (rec_changed) {
                    any_pointer_changed = true;
                    clear_path_prefix (ignored_keys, sm.path);
                    clear_path_prefix (self_edited_keys, sm.path);
                    clear_path_prefix (coord.auto_prompted_keys, sm.path);
                }

                if (sm.state != SubmoduleState.OUT_OF_DATE) {
                    clear_path_prefix (self_edited_keys, sm.path);
                } else {
                    if (!rec_changed && !parent_head_moved && old_head != null && old_head != "" && old_head != head_hex) {
                        self_edited_keys.add (key);
                    }
                    if (!staged_paths.contains (sm.path)
                        && !self_edited_keys.contains (key)
                        && !ignored_keys.contains (key)) {
                        active_out_of_sync.add (sm);
                    }
                }
                prev_recorded.set (sm.path, rec_hex);
                prev_head.set (sm.path, head_hex);
            }

            count = active_out_of_sync.size;
            uninitialised_count = active_uninitialised.size;

            if (count > 0 && settings.submodule_auto_update != SubmoduleAutoUpdate.NEVER) {
                is_uninitialised_notice = false;
                action_label = _("Update");
                if (count == 1) {
                    var sm = active_out_of_sync.get (0);
                    title = _("Submodule '%s' is out of sync with the parent").printf (sm.path);
                    detail = _("The checked-out commit in '%s' differs from the commit recorded by the parent.").printf (sm.path);
                } else {
                    title = ngettext (
                        "%d submodule is out of sync with the parent",
                        "%d submodules are out of sync with the parent",
                        count
                    ).printf (count);
                    detail = _("Checked-out commits differ from the parent's recorded pointers.");
                }
                visible = true;

                if (allow_auto_trigger
                    && any_pointer_changed
                    && !coord.auto_updating
                    && settings.submodule_auto_update == SubmoduleAutoUpdate.ALWAYS) {
                    bool has_unprompted = false;
                    foreach (var sm in active_out_of_sync) {
                        string rec_hex = sm.recorded_oid != null ? ((Oid) sm.recorded_oid).hex : "";
                        string k = "%s=%s".printf (sm.path, rec_hex);
                        if (!coord.auto_prompted_keys.contains (k)) {
                            has_unprompted = true;
                            coord.auto_prompted_keys.add (k);
                        }
                    }
                    if (has_unprompted) {
                        coord.auto_updating = true;
                        auto_updating = true;
                        auto_update_requested (out_of_sync_paths ());
                    }
                }
                return;
            }

            if (uninitialised_count > 0) {
                is_uninitialised_notice = true;
                action_label = _("Initialise");
                if (uninitialised_count == 1) {
                    var sm = active_uninitialised.get (0);
                    title = _("Submodule '%s' isn't initialised").printf (sm.path);
                } else {
                    title = ngettext (
                        "%d submodule isn't initialised",
                        "%d submodules aren't initialised",
                        uninitialised_count
                    ).printf (uninitialised_count);
                }
                detail = _("Initialise submodules to populate their working trees.");
                visible = true;
                return;
            }

            is_uninitialised_notice = false;
            visible = false;
            title = "";
            detail = "";
        }

        private static void clear_path_prefix (Gee.HashSet<string> set, string path) {
            string prefix = "%s=".printf (path);
            var to_del = new Gee.ArrayList<string> ();
            foreach (string item in set) {
                if (item.has_prefix (prefix)) {
                    to_del.add (item);
                }
            }
            foreach (string d in to_del) {
                set.remove (d);
            }
        }
    }
}
