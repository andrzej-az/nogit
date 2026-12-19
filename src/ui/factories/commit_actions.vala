using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Installs the graph commit menu's actions that are not covered by the branch, tag and
     * history installers. Each takes the commit id (or space-separated ids, oldest first) as
     * its string target, re-checks its preconditions and asks before changing anything.
     */
    public class CommitActions : GLib.Object {
        public delegate GLib.File? FolderTestHandler ();

        internal class FolderHandlerBox : GLib.Object {
            public FolderTestHandler handler;

            public FolderHandlerBox (owned FolderTestHandler handler) {
                this.handler = (owned) handler;
            }
        }

        private static FolderHandlerBox? folder_test_handler = null;

        /** Tests: answer Format Patch's folder chooser without showing it (null = cancel). */
        public static void set_folder_test_handler (owned FolderTestHandler? handler) {
            folder_test_handler = (handler == null) ? null : new FolderHandlerBox ((owned) handler);
        }

        public static void install (ActionContext act_ctx, GLib.SimpleActionGroup repo_group) {
            var win_ref = new WeakWindowRef (act_ctx.window);
            var sess_ref = new WeakObjectRef (act_ctx.session);
            var g_ref = (act_ctx.graph != null) ? new WeakObjectRef (act_ctx.graph) : null;
            var cb_ref = (act_ctx.commit_box != null) ? new WeakObjectRef (act_ctx.commit_box) : null;
            var stack_ref = (act_ctx.mode_stack != null) ? new WeakObjectRef (act_ctx.mode_stack) : null;
            string? wt_page = act_ctx.required_page;
            var set_ref = (act_ctx.settings != null) ? new WeakObjectRef (act_ctx.settings) : null;
            var ops = act_ctx.session.operations;

            ActionRegistry.add (repo_group, "merge_commit", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    HistoryActions.run_direct_merge_branch.begin (w, s, target_name (g_ref, param.get_string ()));
                }
            }, ops);

            ActionRegistry.add (repo_group, "rebase_head_to", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    HistoryActions.run_direct_rebase_onto.begin (w, s, target_name (g_ref, param.get_string ()));
                }
            }, ops);

            ActionRegistry.add (repo_group, "ff_merge_commit", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    run_fast_forward.begin (w, s, target_name (g_ref, param.get_string ()));
                }
            }, ops);

            ActionRegistry.add (repo_group, "push_up_to", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                Oid? oid = (param != null) ? Oid.parse (param.get_string ()) : null;
                if (w != null && s != null && oid != null) {
                    run_push_up_to.begin (w, s, oid);
                }
            }, ops);

            ActionRegistry.add (repo_group, "use_commit_message", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                Oid? oid = (param != null) ? Oid.parse (param.get_string ()) : null;
                if (w != null && s != null && oid != null) {
                    run_use_message.begin (w, s, cb_ref, stack_ref, wt_page,
                        (set_ref != null) ? (set_ref.get_obj () as SettingsService) : null, oid);
                }
            });

            ActionRegistry.add (repo_group, "reorder_commits", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                if (w == null || g == null || param == null) {
                    return;
                }
                var ids = CommitCommands.parse_ids (param.get_string ());
                if (ids.size == 0) {
                    return;
                }
                Oid oldest = ids.get (0);
                var cm = g.commit_at (g.row_of_oid (oldest.hex));
                if (cm == null || cm.parents.size != 1) {
                    return;
                }
                Oid base_oid = cm.parents.get (0);
                open_interactive_rebase (w, base_oid.hex);
            }, ops);

            ActionRegistry.add (repo_group, "format_patch", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    var ids = CommitCommands.parse_ids (param.get_string ());
                    if (ids.size > 0) {
                        run_format_patch.begin (w, s, ids);
                    }
                }
            }, ops);

            ActionRegistry.add (repo_group, "edit_commit_message", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                Oid? oid = (param != null) ? Oid.parse (param.get_string ()) : null;
                if (w != null && s != null && g != null && oid != null) {
                    run_edit_message.begin (w, s, g, oid);
                }
            }, ops);

            ActionRegistry.add (repo_group, "edit_commit_author", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                Oid? oid = (param != null) ? Oid.parse (param.get_string ()) : null;
                if (w != null && s != null && g != null && oid != null) {
                    run_edit_author.begin (w, s, g, oid);
                }
            }, ops);

            ActionRegistry.add (repo_group, "squash_commits", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                if (w != null && s != null && g != null && param != null) {
                    var ids = CommitCommands.parse_ids (param.get_string ());
                    if (ids.size >= 2) {
                        run_squash.begin (w, s, g, ids);
                    }
                }
            }, ops);

            ActionRegistry.add (repo_group, "modify_commit", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                Oid? oid = (param != null) ? Oid.parse (param.get_string ()) : null;
                if (w != null && s != null && g != null && oid != null) {
                    run_modify.begin (w, s, g, cb_ref, stack_ref, wt_page, oid);
                }
            }, ops);
        }

        /** Opens the interactive rebase dialog for the commits after `base_hex`. */
        internal static void open_interactive_rebase (Gtk.Window w, string base_hex) {
            var v = View.for_window (w);
            ViewContext? ctx = (v != null && v.context != null) ? v.context.for_interactive_rebase (base_hex) : null;
            View.open_from_context (w, "interactive_rebase", true, true, ctx);
        }

        /** The branch or tag at commit `hex` if the graph knows one, else `hex`. */
        private static string target_name (WeakObjectRef? g_ref, string hex) {
            var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
            if (g != null) {
                int row = g.row_of_oid (hex);
                if (row >= 0) {
                    string name = g.best_ref_name_at (row);
                    if (name != "") {
                        return name;
                    }
                }
            }
            return hex;
        }

        private static string display_name (string target) {
            Oid? oid = Oid.parse (target);
            return oid != null ? oid.short_hex () : target;
        }

        private static async void run_fast_forward (Gtk.Window win, RepositorySession session, string target) {
            var win_ref = new WeakWindowRef (win);
            var plan = CommitCommands.plan_fast_forward (session);
            if (!plan.allowed) {
                yield Confirm.inform (win, plan.refuse_title ?? _("Cannot Fast-Forward"), plan.refuse_body ?? "");
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                _("Fast-Forward Branch?"),
                _("Move '%s' forward to %s? No merge commit is created.").printf (plan.branch, display_name (target)),
                _("Fast-Forward"),
                _("Cancel")
            );
            var w = win_ref.get_window ();
            if (!ok || w == null) {
                return;
            }
            var req = new MergeRequest () {
                target = target,
                mode = MergeMode.FF_ONLY
            };
            yield HistoryActions.run_merge_flow (w, session, req);
        }

        private static async void run_push_up_to (Gtk.Window win, RepositorySession session, Oid oid) {
            var plan = CommitCommands.plan_push_up_to (session);
            if (!plan.allowed) {
                yield Confirm.inform (win, plan.refuse_title ?? _("Cannot Push"), plan.refuse_body ?? "");
                return;
            }
            int count = -1;
            try {
                count = yield session.backend.count_range (
                    session.info, "refs/remotes/%s..%s".printf (plan.upstream_short, oid.hex)
                );
            } catch (GLib.Error e) {
                count = -1;
            }
            if (count == 0) {
                yield Confirm.inform (
                    win, _("Nothing to Push"),
                    _("%s is already on '%s'.").printf (oid.short_hex (), plan.upstream_short)
                );
                return;
            }
            string body = (count > 0)
                ? ngettext (
                    "Push %d commit, up to and including %s, to '%s'? Later commits of '%s' stay local.",
                    "Push %d commits, up to and including %s, to '%s'? Later commits of '%s' stay local.",
                    (ulong) count
                ).printf (count, oid.short_hex (), plan.upstream_short, plan.branch)
                : _("Push the commits up to and including %s to '%s'? Later commits of '%s' stay local.").printf (
                    oid.short_hex (), plan.upstream_short, plan.branch
                );
            bool ok = yield Confirm.ask (win, _("Push Up To Commit?"), body, _("Push"), _("Cancel"));
            if (!ok || session.operations == null) {
                return;
            }
            var req = new PushRequest () {
                remote = plan.remote,
                src_ref = oid.hex,
                dst_ref = plan.dst_ref
            };
            yield session.operations.push (req);
        }

        private static async void run_use_message (
            Gtk.Window win,
            RepositorySession session,
            WeakObjectRef? cb_ref,
            WeakObjectRef? stack_ref,
            string? wt_page,
            SettingsService? settings,
            Oid oid
        ) {
            var win_ref = new WeakWindowRef (win);
            string? text = yield HistoryCommands.load_commit_message (session, oid, null);
            var w = win_ref.get_window ();
            if (w == null || text == null) {
                return;
            }
            var cb = (cb_ref != null) ? (cb_ref.get_obj () as CommitBoxViewModel) : null;
            if (cb != null) {
                cb.message = text;
                var stk = (stack_ref != null) ? (stack_ref.get_obj () as Gtk.Stack) : null;
                if (stk != null && wt_page != null) {
                    stk.set_visible_child_name (wt_page);
                }
                return;
            }
            // No commit box in this window: store the message as the repository's commit draft,
            // which the commit dialog loads when it opens.
            var draft = new CommitDraftHelper (session, settings);
            draft.save_draft (text, false);
            draft.flush_draft ();
            View.open_from (w, "commit_dialog", true);
        }

        private static async GLib.File? choose_folder (Gtk.Window win, string title) {
            if (folder_test_handler != null) {
                return folder_test_handler.handler ();
            }
            var dialog = new Gtk.FileDialog ();
            dialog.set_title (title);
            try {
                return yield dialog.select_folder (win, null);
            } catch (GLib.Error e) {
                return null;   // dismissed
            }
        }

        private static async void run_format_patch (Gtk.Window win, RepositorySession session, Gee.List<Oid?> oids) {
            var win_ref = new WeakWindowRef (win);
            string title = ngettext ("Save %d Patch To", "Save %d Patches To", (ulong) oids.size).printf (oids.size);
            var folder = yield choose_folder (win, title);
            if (folder == null || session.operations == null) {
                return;
            }
            var outcome = yield session.operations.format_patch (oids, folder);
            var w = win_ref.get_window ();
            if (w != null && outcome.ok && outcome.summary != null && folder_test_handler == null) {
                yield Confirm.inform (w, _("Patches Written"), outcome.summary);
            }
        }

        // ---- history rewriting ---------------------------------------------------------------

        private static bool is_head (RepositorySession session, Oid oid) {
            return session.head != null && session.head.oid != null && Oid.equal (session.head.oid, oid);
        }

        /** The single parent of `oid` from the graph, or null (root or merge commit, or not loaded). */
        private static string? parent_hex_of (GraphPanelViewModel g, Oid oid) {
            var cm = g.commit_at (g.row_of_oid (oid.hex));
            if (cm == null || cm.parents.size != 1) {
                return null;
            }
            Oid p = cm.parents.get (0);
            return p.hex;
        }

        /** Asks before rewriting commits that are already on a remote branch; true to go on. */
        private static async bool confirm_published (Gtk.Window win, GraphPanelViewModel g, Gee.List<Oid?> oids) {
            int published = 0;
            foreach (var o in oids) {
                if (g.is_published (g.row_of_oid (o.hex))) {
                    published++;
                }
            }
            if (published == 0) {
                return true;
            }
            return yield Confirm.ask (
                win,
                _("Rewrite Pushed Commits?"),
                ngettext (
                    "%d of these commits is already on a remote branch. Rewriting it means the branch must be force-pushed, and others who fetched it will have to rebase.",
                    "%d of these commits are already on a remote branch. Rewriting them means the branch must be force-pushed, and others who fetched it will have to rebase.",
                    (ulong) published
                ).printf (published),
                _("Rewrite"),
                _("Cancel")
            );
        }

        private static Gee.List<Oid?> single (Oid oid) {
            var l = new Gee.ArrayList<Oid?> ();
            l.add (oid);
            return l;
        }

        private static async void inform_error (Gtk.Window? win, string title, GLib.Error e) {
            if (win != null) {
                yield Confirm.inform (win, title, e.message);
            }
        }

        private static async void run_edit_message (Gtk.Window win, RepositorySession session, GraphPanelViewModel g, Oid oid) {
            var win_ref = new WeakWindowRef (win);
            string? text = yield HistoryCommands.load_commit_message (session, oid, null);
            var w = win_ref.get_window ();
            if (w == null || text == null) {
                return;
            }
            var ivm = new InputDialogViewModel (_("Edit Commit Message"), null, "", _("Save")) {
                banner_subtitle = _("Commit %s").printf (oid.short_hex ()),
                show_entry = false,
                show_message = true,
                message_label = _("Message:"),
                message = text
            };
            if (!(yield InputDialogView.ask (w, ivm))) {
                return;
            }
            string msg = ivm.message.strip ();
            w = win_ref.get_window ();
            if (w == null || msg == text.strip ()) {
                return;
            }
            if (msg == "") {
                yield Confirm.inform (w, _("Empty Message"), _("A commit message cannot be empty."));
                return;
            }
            if (!(yield confirm_published (w, g, single (oid))) || session.operations == null) {
                return;
            }
            if (is_head (session, oid)) {
                var req = new CommitRequest () {
                    message = msg,
                    amend = true,
                    only_paths = new Gee.ArrayList<string> ()   // message only, nothing from the index
                };
                yield session.operations.commit (req);
                return;
            }
            string? base_hex = parent_hex_of (g, oid);
            if (base_hex == null) {
                return;
            }
            try {
                var req = yield CommitRewrite.reword_request (session, base_hex, oid, msg);
                w = win_ref.get_window ();
                if (w != null) {
                    yield HistoryActions.run_rebase_flow (w, session, req);
                }
            } catch (GLib.Error e) {
                yield inform_error (win_ref.get_window (), _("Cannot Edit Message"), e);
            }
        }

        private static async void run_edit_author (Gtk.Window win, RepositorySession session, GraphPanelViewModel g, Oid oid) {
            var win_ref = new WeakWindowRef (win);
            var cm = g.commit_at (g.row_of_oid (oid.hex));
            if (cm == null) {
                // The graph may still be reloading after the previous change.
                cm = yield HistoryCommands.load_commit_by_oid (session, oid);
            }
            var ask_win = win_ref.get_window ();
            if (cm == null || ask_win == null) {
                return;
            }
            string current = "%s <%s>".printf (cm.author.name, cm.author.email);
            var ivm = new InputDialogViewModel (
                _("Edit Author"), _("Author:"), current, _("Save"),
                (val) => CommitHelpers.validate_author (val)
            ) {
                banner_subtitle = _("Commit %s: %s").printf (oid.short_hex (), cm.subject),
                entry_placeholder = _("Name <email>")
            };
            if (!(yield InputDialogView.ask (ask_win, ivm))) {
                return;
            }
            string author = ivm.value.strip ();
            var w = win_ref.get_window ();
            if (w == null || author == current) {
                return;
            }
            if (!(yield confirm_published (w, g, single (oid))) || session.operations == null) {
                return;
            }
            if (is_head (session, oid)) {
                string? text = yield HistoryCommands.load_commit_message (session, oid, cm.subject);
                if (text == null || session.operations == null) {
                    return;
                }
                var req = new CommitRequest () {
                    message = text,
                    amend = true,
                    author = author,
                    only_paths = new Gee.ArrayList<string> ()
                };
                yield session.operations.commit (req);
                return;
            }
            string? base_hex = parent_hex_of (g, oid);
            if (base_hex == null) {
                return;
            }
            try {
                var req = yield CommitRewrite.author_request (session, base_hex, oid, author);
                w = win_ref.get_window ();
                if (w != null) {
                    yield HistoryActions.run_rebase_flow (w, session, req);
                }
            } catch (GLib.Error e) {
                yield inform_error (win_ref.get_window (), _("Cannot Edit Author"), e);
            }
        }

        private static async void run_squash (
            Gtk.Window win, RepositorySession session, GraphPanelViewModel g, Gee.List<Oid?> oldest_first
        ) {
            var win_ref = new WeakWindowRef (win);
            string? base_hex = parent_hex_of (g, oldest_first.get (0));
            if (base_hex == null) {
                return;
            }
            RebasePlanViewModel? plan = null;
            try {
                plan = yield CommitRewrite.prepare_squash (session, base_hex, oldest_first);
            } catch (GLib.Error e) {
                yield inform_error (win_ref.get_window (), _("Cannot Squash"), e);
                return;
            }
            var w = win_ref.get_window ();
            if (w == null) {
                plan.dispose_vm ();
                return;
            }
            int n = oldest_first.size;
            var ivm = new InputDialogViewModel (_("Squash Commits"), null, "", _("Squash")) {
                banner_subtitle = ngettext ("Combine %d commit into one", "Combine %d commits into one", (ulong) n).printf (n),
                show_entry = false,
                show_message = true,
                message_label = _("Message of the combined commit:"),
                message = CommitRewrite.squash_default_message (plan)
            };
            bool ok = yield InputDialogView.ask (w, ivm);
            w = win_ref.get_window ();
            string msg = ivm.message.strip ();
            if (!ok || w == null || msg == "" || !(yield confirm_published (w, g, oldest_first))) {
                plan.dispose_vm ();
                return;
            }
            try {
                var req = CommitRewrite.squash_request (plan, msg);
                w = win_ref.get_window ();
                if (w != null) {
                    yield HistoryActions.run_rebase_flow (w, session, req);
                }
            } catch (GLib.Error e) {
                yield inform_error (win_ref.get_window (), _("Cannot Squash"), e);
            }
        }

        /*
         * Modify or Split Commit: rebase, stop at the commit, then soft-reset it so its changes
         * are staged and its message is in the commit box. Commit once (modify) or several
         * times (split), then Continue; Continue with the changes still staged re-creates the
         * commit with its original message.
         */
        private static async void run_modify (
            Gtk.Window win,
            RepositorySession session,
            GraphPanelViewModel g,
            WeakObjectRef? cb_ref,
            WeakObjectRef? stack_ref,
            string? wt_page,
            Oid oid
        ) {
            var win_ref = new WeakWindowRef (win);
            string? base_hex = parent_hex_of (g, oid);
            if (base_hex == null) {
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                _("Modify or Split Commit?"),
                _("The branch is rebased up to %s and stops there with the commit's changes staged and its message in the commit box.\n\nCommit them once to modify the commit, or in several commits to split it, then press Continue.").printf (
                    oid.short_hex ()
                ),
                _("Start"),
                _("Cancel")
            );
            var w = win_ref.get_window ();
            if (!ok || w == null || !(yield confirm_published (w, g, single (oid)))) {
                return;
            }
            string? text = yield HistoryCommands.load_commit_message (session, oid, null);
            RebaseRequest req;
            try {
                req = yield CommitRewrite.edit_request (session, base_hex, oid);
            } catch (GLib.Error e) {
                yield inform_error (win_ref.get_window (), _("Cannot Modify Commit"), e);
                return;
            }
            w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            yield HistoryActions.run_rebase_flow (w, session, req);
            var op = session.operation;
            if (session.operations == null || op.kind != RepoState.REBASE_INTERACTIVE
                || op.stopped_oid == null || !Oid.equal (op.stopped_oid, oid)) {
                return;
            }
            Oid parent = Oid (base_hex);
            yield session.operations.reset_with_summary (
                parent, ResetMode.SOFT, _("Stopped at %s: its changes are staged").printf (oid.short_hex ())
            );
            var cb = (cb_ref != null) ? (cb_ref.get_obj () as CommitBoxViewModel) : null;
            if (cb != null && text != null) {
                cb.message = text;
                var stk = (stack_ref != null) ? (stack_ref.get_obj () as Gtk.Stack) : null;
                if (stk != null && wt_page != null) {
                    stk.set_visible_child_name (wt_page);
                }
            }
        }
    }
}
