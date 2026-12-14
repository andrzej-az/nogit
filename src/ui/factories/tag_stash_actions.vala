using NoGit.Core;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Installs repository-level tag and stash actions (`repo.add_tag`, `create_tag_at`,
     * `delete_tag`, `save_stash`, `apply_stash`, `apply_stash_index`, `pop_stash_index`,
     * `drop_stash_index`, `show_stash_changes`) on main and log windows.
     */
    public class TagAndStashActions : GLib.Object {

        public static void install (
            Gtk.Window window,
            GLib.SimpleActionGroup group,
            RepositorySession session,
            BranchesPanelViewModel branches,
            GraphPanelViewModel? graph = null,
            Gtk.Stack? mode_stack = null
        ) {
            var win_ref = new WeakWindowRef (window);
            var sess_ref = new WeakObjectRef (session);
            var br_ref = new WeakObjectRef (branches);
            var g_ref = (graph != null) ? new WeakObjectRef (graph) : null;
            var stack_ref = (mode_stack != null) ? new WeakObjectRef (mode_stack) : null;
            var ops = session.operations;

            if (group.lookup_action ("add_tag") == null) {
                var act = new GLib.SimpleAction ("add_tag", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    var st = (stack_ref != null) ? (stack_ref.get_obj () as Gtk.Stack) : null;
                    if (w == null || s == null) {
                        return;
                    }
                    bool use_graph = (g != null && g.selected_commit != null
                        && (st == null || (st.get_visible_child_name () ?? "") == "page_history"));
                    Oid? target = use_graph
                        ? g.selected_commit.oid
                        : ((s.head != null && !s.head.unborn) ? s.head.oid : null);
                    string? label = use_graph ? g.selected_commit.oid.short_hex () : null;
                    run_add_tag.begin (w, s, target, label);
                });
                group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (group.lookup_action ("create_tag_at") == null) {
                var act = new GLib.SimpleAction ("create_tag_at", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w == null || s == null || param == null) {
                        return;
                    }
                    Oid? oid = Oid.parse (param.get_string ());
                    if (oid != null) {
                        run_add_tag.begin (w, s, oid, oid.short_hex ());
                    }
                });
                group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (group.lookup_action ("delete_tag") == null) {
                var act = new GLib.SimpleAction ("delete_tag", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null && param != null) {
                        run_delete_tag.begin (w, s, param.get_string ());
                    }
                });
                group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (group.lookup_action ("save_stash") == null) {
                var act = new GLib.SimpleAction ("save_stash", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null) {
                        run_save_stash.begin (w, s);
                    }
                });
                group.add_action (act);
                ActionState.bind_enabled (act, branches, "has-local-changes", ops);
            }

            if (group.lookup_action ("apply_stash") == null) {
                var act = new GLib.SimpleAction ("apply_stash", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var b = br_ref.get_obj () as BranchesPanelViewModel;
                    if (w != null && s != null && b != null) {
                        run_apply_latest_stash.begin (w, s, b);
                    }
                });
                group.add_action (act);
                ActionState.bind_enabled (act, branches, "has-stashes", ops);
            }

            if (group.lookup_action ("apply_stash_index") == null) {
                var act = new GLib.SimpleAction ("apply_stash_index", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    int idx = -1;
                    Oid? expected_oid = null;
                    if (s != null && s.operations != null && parse_stash_target (param, out idx, out expected_oid)) {
                        s.operations.stash_apply.begin (idx, false, expected_oid);
                    }
                });
                group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (group.lookup_action ("pop_stash_index") == null) {
                var act = new GLib.SimpleAction ("pop_stash_index", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    int idx = -1;
                    Oid? expected_oid = null;
                    if (s != null && s.operations != null && parse_stash_target (param, out idx, out expected_oid)) {
                        s.operations.stash_apply.begin (idx, true, expected_oid);
                    }
                });
                group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (group.lookup_action ("drop_stash_index") == null) {
                var act = new GLib.SimpleAction ("drop_stash_index", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var b = br_ref.get_obj () as BranchesPanelViewModel;
                    int idx = -1;
                    Oid? expected_oid = null;
                    if (w != null && s != null && b != null && parse_stash_target (param, out idx, out expected_oid)) {
                        run_drop_stash.begin (w, s, b, idx, expected_oid);
                    }
                });
                group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (group.lookup_action ("show_stash_changes") == null) {
                var act = new GLib.SimpleAction ("show_stash_changes", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var b = br_ref.get_obj () as BranchesPanelViewModel;
                    int idx = -1;
                    Oid? expected_oid = null;
                    if (w == null || s == null || b == null || !parse_stash_target (param, out idx, out expected_oid)) {
                        return;
                    }
                    var entry = b.stash_at (idx);
                    Oid? target_oid = expected_oid;
                    if (target_oid == null && entry != null) {
                        target_oid = entry.oid;
                    }
                    if (target_oid != null) {
                        run_show_stash_changes.begin (w, s, target_oid);
                    }
                });
                group.add_action (act);
            }
        }

        private static async void run_add_tag (
            Gtk.Window win,
            RepositorySession session,
            Oid? target,
            string? target_label
        ) {
            if (session.operations == null) {
                return;
            }
            if (target == null) {
                yield Confirm.inform (
                    win,
                    _("Cannot Create Tag"),
                    _("No commits yet — create a commit before adding a tag.")
                );
                return;
            }
            var ivm = InputDialogViewModel.for_add_tag (session, target, target_label);
            bool ok = yield InputDialogView.ask (win, ivm);
            if (!ok) {
                return;
            }
            string name = ivm.value.strip ();
            yield TagStashCommands.create_tag (session, target, name, ivm.message);
        }

        private static async void run_delete_tag (Gtk.Window win, RepositorySession session, string name) {
            if (session.operations == null) {
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                _("Delete Tag '%s'?").printf (name),
                _("Delete local tag '%s'?").printf (name),
                _("Delete"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            if (session.operations != null) {
                yield session.operations.delete_tag (name);
            }
        }

        private static async void run_save_stash (Gtk.Window win, RepositorySession session) {
            if (session.operations == null) {
                return;
            }
            var ivm = InputDialogViewModel.for_save_stash (session);
            bool ok = yield InputDialogView.ask (win, ivm);
            if (!ok) {
                return;
            }
            yield TagStashCommands.save_stash (session, ivm.value, ivm.check1_active, ivm.check2_active);
        }

        private static async void run_apply_latest_stash (
            Gtk.Window win,
            RepositorySession session,
            BranchesPanelViewModel branches
        ) {
            var entry = branches.stash_at (0);
            if (session.operations == null || entry == null) {
                return;
            }
            int choice = yield Confirm.choose (
                win,
                _("Apply Latest Stash"),
                _("Apply %s (%s)?\n\nChoose \"Apply and Drop\" to pop it from the stash list, or \"Apply\" to keep it.").printf (
                    "stash@{%d}".printf (entry.index), entry.message
                ),
                { "Cancel", "Apply", "Apply and Drop" },
                1,
                0
            );
            if (choice == 1 && session.operations != null) {
                yield session.operations.stash_apply (entry.index, false, entry.oid);
            } else if (choice == 2 && session.operations != null) {
                yield session.operations.stash_apply (entry.index, true, entry.oid);
            }
        }

        private static async void run_drop_stash (
            Gtk.Window win,
            RepositorySession session,
            BranchesPanelViewModel branches,
            int index,
            Oid? expected_oid
        ) {
            if (session.operations == null) {
                return;
            }
            string detail = TagStashCommands.format_stash_detail (branches, index, expected_oid);
            bool ok = yield Confirm.ask (
                win,
                _("Drop Stash?"),
                _("Drop %s?\n\nThis permanently removes the stashed changes.").printf (detail),
                _("Drop"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            if (session.operations != null) {
                yield session.operations.stash_drop (index, expected_oid);
            }
        }

        private static async void run_show_stash_changes (
            Gtk.Window win,
            RepositorySession session,
            Oid stash_oid
        ) {
            var win_ref = new WeakWindowRef (win);
            var res = yield TagStashCommands.load_stash_commit (session, stash_oid);
            if (res.commit == null) {
                var w_err = win_ref.get_window ();
                if (w_err != null) {
                    yield Confirm.inform (w_err, _("Cannot Open Stash Changes"), res.error_message ?? _("Failed to inspect stash."));
                }
                return;
            }
            var w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            var view = View.for_window (w);
            ViewContext? ctx = (view != null && view.context != null)
                ? view.context.for_inspect_commit (res.commit)
                : null;
            View.open_from_context (w, "log_window", false, true, ctx);
        }

        private static bool parse_stash_target (GLib.Variant? param, out int index, out Oid? expected_oid) {
            index = -1;
            expected_oid = null;
            return param != null && TagStashCommands.parse_stash_target (param.get_string (), out index, out expected_oid);
        }
    }
}
