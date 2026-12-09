using NoGit.Core;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * In-progress operation banner shown under the toolbar in the Log, Working Tree,
     * and Standard windows whenever {@link RepositorySession.operation} is active.
     */
    public class OperationBanner : GLib.Object {
        public Gtk.Revealer revealer { get; private set; }
        public OperationBannerViewModel view_model { get; private set; }
        public Gtk.Button abort_button { get; private set; }
        public Gtk.Button continue_button { get; private set; }
        public Gtk.Button skip_button { get; private set; }
        public Gtk.Button solver_button { get; private set; }
        public Gtk.Button commit_button { get; private set; }
        public Gtk.Button amend_button { get; private set; }
        public Gtk.Button gf_finish_button { get; private set; }
        public Gtk.Button gf_cancel_button { get; private set; }
        public Gtk.Button restore_stash_button { get; private set; }
        public Gtk.Button dismiss_stash_button { get; private set; }
        public Gtk.Button rebuild_index_button { get; private set; }
        public Gtk.Button absorb_gitdirs_button { get; private set; }

        private Gtk.Box outer_box;
        private Gtk.Label title_lbl;
        private Gtk.Label detail_lbl;
        private Gtk.Label stash_lbl;
        private Gtk.Label gf_note_lbl;
        private Gtk.Expander conflicts_expander;
        private Gtk.ListBox conflicts_list;
        private WeakWindowRef win_ref;

        private OperationBanner (Gtk.Window win, OperationBannerViewModel vm, Gtk.Button? existing_abort_btn) {
            this.win_ref = new WeakWindowRef (win);
            this.view_model = vm;

            revealer = new Gtk.Revealer ();
            revealer.set_transition_type (Gtk.RevealerTransitionType.SLIDE_DOWN);
            revealer.set_transition_duration (120);

            outer_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            outer_box.set_margin_start (6);
            outer_box.set_margin_end (6);
            outer_box.set_margin_top (4);
            outer_box.set_margin_bottom (4);
            outer_box.add_css_class ("sg-banner-info");

            var top_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            var text_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text_box.set_hexpand (true);
            text_box.set_valign (Gtk.Align.CENTER);

            title_lbl = new Gtk.Label ("");
            title_lbl.set_xalign (0);
            title_lbl.add_css_class ("heading");
            text_box.append (title_lbl);

            detail_lbl = new Gtk.Label ("");
            detail_lbl.set_xalign (0);
            detail_lbl.add_css_class ("sg-secondary");
            text_box.append (detail_lbl);

            stash_lbl = new Gtk.Label ("");
            stash_lbl.set_xalign (0);
            stash_lbl.add_css_class ("sg-muted");
            stash_lbl.set_visible (false);
            text_box.append (stash_lbl);

            gf_note_lbl = new Gtk.Label ("");
            gf_note_lbl.set_xalign (0);
            gf_note_lbl.add_css_class ("sg-muted");
            gf_note_lbl.set_visible (false);
            text_box.append (gf_note_lbl);

            top_row.append (text_box);

            var btn_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            btn_box.set_valign (Gtk.Align.CENTER);

            var w_ref = this.win_ref;

            gf_finish_button = new Gtk.Button.with_label (_("Finish Remaining Steps"));
            gf_finish_button.add_css_class ("sg-compact-btn");
            gf_finish_button.add_css_class ("sg-primary-btn");
            gf_finish_button.set_visible (false);
            btn_box.append (gf_finish_button);

            gf_cancel_button = new Gtk.Button.with_label (_("Cancel Finish"));
            gf_cancel_button.add_css_class ("sg-compact-btn");
            gf_cancel_button.set_visible (false);
            btn_box.append (gf_cancel_button);

            restore_stash_button = new Gtk.Button.with_label (_("Restore"));
            restore_stash_button.add_css_class ("sg-compact-btn");
            restore_stash_button.add_css_class ("sg-primary-btn");
            restore_stash_button.set_action_name ("repo.restore_nogit_autostash");
            restore_stash_button.set_visible (false);
            btn_box.append (restore_stash_button);

            dismiss_stash_button = new Gtk.Button.with_label (_("Dismiss"));
            dismiss_stash_button.add_css_class ("sg-compact-btn");
            dismiss_stash_button.set_action_name ("repo.dismiss_nogit_autostash");
            dismiss_stash_button.set_visible (false);
            btn_box.append (dismiss_stash_button);

            rebuild_index_button = new Gtk.Button.with_label (_("Rebuild index (git read-tree HEAD)…"));
            rebuild_index_button.set_name ("banner_rebuild_index_btn");
            rebuild_index_button.add_css_class ("sg-compact-btn");
            rebuild_index_button.add_css_class ("destructive-action");
            rebuild_index_button.set_visible (false);
            btn_box.append (rebuild_index_button);

            absorb_gitdirs_button = new Gtk.Button.with_label (_("Absorb .git Dirs…"));
            absorb_gitdirs_button.set_name ("banner_absorb_gitdirs_btn");
            absorb_gitdirs_button.add_css_class ("sg-compact-btn");
            absorb_gitdirs_button.add_css_class ("sg-primary-btn");
            absorb_gitdirs_button.set_visible (false);
            btn_box.append (absorb_gitdirs_button);

            solver_button = new Gtk.Button.with_label (_("Conflict Solver"));
            solver_button.add_css_class ("sg-compact-btn");
            solver_button.add_css_class ("sg-primary-btn");
            btn_box.append (solver_button);

            amend_button = new Gtk.Button.with_label (_("Amend…"));
            amend_button.add_css_class ("sg-compact-btn");
            btn_box.append (amend_button);

            commit_button = new Gtk.Button.with_label (_("Commit…"));
            commit_button.add_css_class ("sg-compact-btn");
            commit_button.add_css_class ("sg-primary-btn");
            btn_box.append (commit_button);

            continue_button = new Gtk.Button.with_label (_("Continue"));
            continue_button.add_css_class ("sg-compact-btn");
            continue_button.add_css_class ("sg-primary-btn");
            continue_button.set_action_name ("repo.continue_operation");
            btn_box.append (continue_button);

            skip_button = new Gtk.Button.with_label (_("Skip"));
            skip_button.add_css_class ("sg-compact-btn");
            skip_button.set_action_name ("repo.skip_operation");
            btn_box.append (skip_button);

            if (existing_abort_btn != null) {
                var old_parent = existing_abort_btn.get_parent () as Gtk.Box;
                if (old_parent != null) {
                    old_parent.remove (existing_abort_btn);
                }
                abort_button = existing_abort_btn;
            } else {
                abort_button = new Gtk.Button.with_label (_("Abort"));
                abort_button.add_css_class ("sg-compact-btn");
                abort_button.set_action_name ("repo.abort_operation");
            }
            btn_box.append (abort_button);

            top_row.append (btn_box);
            outer_box.append (top_row);

            conflicts_expander = new Gtk.Expander ("");
            conflicts_list = new Gtk.ListBox ();
            conflicts_list.set_selection_mode (Gtk.SelectionMode.SINGLE);
            conflicts_list.add_css_class ("sg-compact-list");

            var scroller = new Gtk.ScrolledWindow ();
            scroller.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
            scroller.set_max_content_height (140);
            scroller.set_propagate_natural_height (true);
            scroller.set_child (conflicts_list);
            conflicts_expander.set_child (scroller);
            outer_box.append (conflicts_expander);

            revealer.set_child (outer_box);

            wire_static (this, vm, w_ref);
        }

        /* Static on purpose: Vala lambdas inside instance methods capture `this` even when unused. */
        private static void wire_static (OperationBanner banner, OperationBannerViewModel vm, WeakWindowRef w_ref) {
            banner.solver_button.clicked.connect (() => {
                var w = w_ref.get_window ();
                if (w != null) {
                    ((Gtk.Widget) w).activate_action ("repo.conflict_solver", null);
                }
            });
            banner.amend_button.clicked.connect (() => {
                var w = w_ref.get_window ();
                if (w != null) {
                    var dlg = View.open_from (w, "commit_dialog", true);
                    var cv = (dlg != null) ? (View.for_window (dlg) as CommitDialogView) : null;
                    if (cv != null && cv.view_model != null) {
                        cv.view_model.amend = true;
                    }
                }
            });
            banner.commit_button.clicked.connect (() => {
                var w = w_ref.get_window ();
                if (w != null) {
                    ((Gtk.Widget) w).activate_action ("repo.commit", null);
                }
            });
            banner.gf_finish_button.clicked.connect (() => {
                var w = w_ref.get_window ();
                if (w != null) {
                    ((Gtk.Widget) w).activate_action ("repo.gf_resume_finish", null);
                }
            });
            banner.gf_cancel_button.clicked.connect (() => {
                var w = w_ref.get_window ();
                if (w != null) {
                    ((Gtk.Widget) w).activate_action ("repo.gf_cancel_finish", null);
                }
            });
            var vm_ref = new WeakObjectRef (vm);
            banner.rebuild_index_button.clicked.connect (() => {
                var w = w_ref.get_window ();
                var v = vm_ref.get_obj () as OperationBannerViewModel;
                if (v != null && v.session.operations != null) {
                    ErrorPresenter.confirm_rebuild_index.begin (w, v.session.operations);
                }
            });
            banner.absorb_gitdirs_button.clicked.connect (() => {
                var w = w_ref.get_window ();
                var v = vm_ref.get_obj () as OperationBannerViewModel;
                if (v != null && v.session.operations != null) {
                    Confirm.ask.begin (
                        w,
                        _("Absorb Embedded Submodule .git Directories?"),
                        _("Run `git submodule absorbgitdirs` to relocate embedded submodule .git directories into .git/modules/?"),
                        _("Absorb .git Dirs"),
                        _("Cancel"),
                        (co, cr) => {
                            if (Confirm.ask.end (cr)) {
                                v.session.operations.submodule_absorbgitdirs.begin ();
                            }
                        }
                    );
                }
            });
            banner.conflicts_list.bind_model (vm.conflicted, (obj) => {
                return create_conflict_row_widget (obj, w_ref);
            });
            banner.conflicts_list.row_activated.connect ((row) => {
                activate_conflict_row (row, w_ref);
            });

            vm.bind_property ("visible", banner.revealer, "reveal-child", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("visible", banner.revealer, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("title", banner.title_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("detail", banner.detail_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("stash-note", banner.stash_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("has-conflicts", banner.solver_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-open-solver", banner.solver_button, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-amend", banner.amend_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("show-commit", banner.commit_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-commit", banner.commit_button, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("show-continue", banner.continue_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-continue", banner.continue_button, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("continue-tooltip", banner.continue_button, "tooltip-text", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-skip", banner.skip_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-abort", banner.abort_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("abort-label", banner.abort_button, "label", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("show-git-flow-finish", banner.gf_finish_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("show-git-flow-finish", banner.gf_cancel_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("show-restore-autostash", banner.restore_stash_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("show-restore-autostash", banner.dismiss_stash_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("show-rebuild-index", banner.rebuild_index_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("show-absorb-gitdirs", banner.absorb_gitdirs_button, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("has-conflicts", banner.conflicts_expander, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("conflicts-expander-label", banner.conflicts_expander, "label", GLib.BindingFlags.SYNC_CREATE);

            var self_ref = new WeakObjectRef (banner);
            vm.notify["is-warning"].connect (() => {
                var self = self_ref.get_obj () as OperationBanner;
                if (self != null) {
                    self.sync_style ();
                }
            });
            vm.notify["stash-note"].connect (() => {
                var self = self_ref.get_obj () as OperationBanner;
                if (self != null) {
                    self.stash_lbl.set_visible (self.view_model.stash_note != "");
                }
            });
            vm.notify["git-flow-note"].connect (() => {
                var self = self_ref.get_obj () as OperationBanner;
                if (self != null) {
                    string? n = self.view_model.git_flow_note;
                    self.gf_note_lbl.set_text (n ?? "");
                    self.gf_note_lbl.set_visible (n != null && n != "");
                }
            });
            banner.sync_style ();
            banner.stash_lbl.set_visible (vm.stash_note != "");
            banner.gf_note_lbl.set_text (vm.git_flow_note ?? "");
            banner.gf_note_lbl.set_visible (vm.git_flow_note != null && vm.git_flow_note != "");
        }

        private static Gtk.Widget create_conflict_row_widget (GLib.Object obj, WeakWindowRef win_r) {
            var item = (ConflictedFileRow) obj;
            var row = new Gtk.ListBoxRow ();
            row.set_data<string> ("nogit-conflict-path", item.path);

            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            box.set_margin_start (6);
            box.set_margin_end (6);
            box.set_margin_top (3);
            box.set_margin_bottom (3);

            if (item.is_submodule) {
                var sub_img = new Gtk.Image.from_icon_name ("sg-submodule-symbolic");
                sub_img.set_pixel_size (14);
                sub_img.set_tooltip_text (_("Submodule"));
                box.append (sub_img);
            }

            var path_lbl = new Gtk.Label (item.path);
            path_lbl.set_xalign (0);
            path_lbl.set_hexpand (true);
            path_lbl.set_ellipsize (Pango.EllipsizeMode.MIDDLE);
            box.append (path_lbl);

            var kind_lbl = new Gtk.Label (item.kind_label);
            kind_lbl.add_css_class ("sg-muted");
            box.append (kind_lbl);

            row.set_child (box);

            var dbl = new Gtk.GestureClick ();
            dbl.set_button (1);
            var row_ref = new WeakObjectRef (row);
            dbl.released.connect ((n_press, x, y) => {
                if (n_press == 2) {
                    var r = row_ref.get_obj () as Gtk.ListBoxRow;
                    var w = win_r.get_window ();
                    if (r != null && w != null) {
                        string? p = r.get_data<string> ("nogit-conflict-path");
                        if (p != null) {
                            ToolActions.open (w, "conflict_solver", new FileTarget (p));
                        }
                    }
                }
            });
            row.add_controller (dbl);

            var rclick = new Gtk.GestureClick ();
            rclick.set_button (3);
            rclick.pressed.connect ((n_press, x, y) => {
                var r = row_ref.get_obj () as Gtk.ListBoxRow;
                if (r == null) {
                    return;
                }
                string? p = r.get_data<string> ("nogit-conflict-path");
                if (p == null) {
                    return;
                }
                var menu = new GLib.Menu ();
                menu.append (_("Resolve in Conflict Solver…"), "repo.conflict_solver");
                var sec = new GLib.Menu ();
                var mi_cur = new GLib.MenuItem (_("Use Current"), null);
                mi_cur.set_action_and_target_value ("repo.resolve_conflict", new GLib.Variant ("(ss)", p, "use_current"));
                sec.append_item (mi_cur);
                var mi_inc = new GLib.MenuItem (_("Use Incoming"), null);
                mi_inc.set_action_and_target_value ("repo.resolve_conflict", new GLib.Variant ("(ss)", p, "use_incoming"));
                sec.append_item (mi_inc);
                var mi_del = new GLib.MenuItem (_("Delete File"), null);
                mi_del.set_action_and_target_value ("repo.resolve_conflict", new GLib.Variant ("(ss)", p, "delete"));
                sec.append_item (mi_del);
                var mi_rst = new GLib.MenuItem (_("Restart Merge of This File…"), null);
                mi_rst.set_action_and_target_value ("repo.resolve_conflict", new GLib.Variant ("(ss)", p, "restore"));
                sec.append_item (mi_rst);
                menu.append_section (null, sec);

                ContextMenu.popup_at (r, menu, x, y);
            });
            row.add_controller (rclick);

            return row;
        }

        private static void activate_conflict_row (Gtk.ListBoxRow row, WeakWindowRef win_r) {
            var w = win_r.get_window ();
            string? p = row.get_data<string> ("nogit-conflict-path");
            if (w != null && p != null) {
                ToolActions.open (w, "conflict_solver", new FileTarget (p));
            }
        }

        private void sync_style () {
            if (view_model.is_warning) {
                outer_box.remove_css_class ("sg-banner-info");
                outer_box.add_css_class ("sg-banner-warning");
            } else {
                outer_box.remove_css_class ("sg-banner-warning");
                outer_box.add_css_class ("sg-banner-info");
            }
        }

        public static OperationBanner? attach_before (
            Gtk.Widget? anchor,
            Gtk.Window win,
            OperationBannerViewModel vm,
            Gtk.Button? existing_abort_btn = null
        ) {
            if (anchor == null) {
                return null;
            }
            var parent = anchor.get_parent () as Gtk.Box;
            if (parent == null) {
                return null;
            }
            var banner = new OperationBanner (win, vm, existing_abort_btn);
            var prev = anchor.get_prev_sibling ();
            if (prev != null) {
                parent.insert_child_after (banner.revealer, prev);
            } else {
                parent.prepend (banner.revealer);
            }
            win.set_data<OperationBanner> ("nogit-op-banner", banner);
            WindowAttachments.of (win).track_data ("nogit-op-banner");
            return banner;
        }
    }

    /**
     * One-time info bar offering `git commit-graph write --reachable` and `git maintenance start`
     * when a repository exceeds 50,000 commits without a commit-graph file.
     */
    public class CommitGraphOfferBanner : GLib.Object {
        public const int COMMIT_THRESHOLD = 50000;
        private static Gee.HashSet<string>? dismissed_repos = null;

        public static void attach_before (
            Gtk.Widget? anchor,
            Gtk.Window win,
            RepositorySession session,
            GraphPanelViewModel graph
        ) {
            if (anchor == null || session.info.has_commit_graph || session.operations == null) {
                return;
            }
            if (dismissed_repos == null) {
                dismissed_repos = new Gee.HashSet<string> ();
            }
            if (dismissed_repos.contains (session.repo_key)) {
                return;
            }
            var parent = anchor.get_parent () as Gtk.Box;
            if (parent == null) {
                return;
            }

            var revealer = new Gtk.Revealer ();
            revealer.set_transition_type (Gtk.RevealerTransitionType.SLIDE_DOWN);
            revealer.set_transition_duration (120);
            revealer.set_visible (false);
            revealer.set_reveal_child (false);

            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            box.add_css_class ("sg-banner-info");
            box.set_margin_start (6);
            box.set_margin_end (6);
            box.set_margin_top (4);
            box.set_margin_bottom (4);

            var lbl = new Gtk.Label (_("Large history without a commit-graph index."));
            lbl.set_xalign (0);
            lbl.set_hexpand (true);
            lbl.set_ellipsize (Pango.EllipsizeMode.END);
            box.append (lbl);

            var write_btn = new Gtk.Button.with_label (_("Speed up history (git commit-graph write --reachable)"));
            write_btn.add_css_class ("sg-compact-btn");
            write_btn.add_css_class ("sg-primary-btn");
            box.append (write_btn);

            var maint_btn = new Gtk.Button.with_label (_("Enable git maintenance start"));
            maint_btn.add_css_class ("sg-compact-btn");
            maint_btn.set_visible (false);
            box.append (maint_btn);

            var dismiss_btn = new Gtk.Button.with_label (_("Dismiss"));
            dismiss_btn.add_css_class ("sg-compact-btn");
            box.append (dismiss_btn);

            revealer.set_child (box);
            var prev = anchor.get_prev_sibling ();
            if (prev != null) {
                parent.insert_child_after (revealer, prev);
            } else {
                parent.prepend (revealer);
            }
            win.set_data<Gtk.Revealer> ("nogit-cg-offer-banner", revealer);
            WindowAttachments.of (win).track_data ("nogit-cg-offer-banner");

            var rev_ref = new WeakObjectRef (revealer);
            var sess_ref = new WeakObjectRef (session);
            var g_ref = new WeakObjectRef (graph);
            var lbl_ref = new WeakObjectRef (lbl);
            var wbtn_ref = new WeakObjectRef (write_btn);
            var mbtn_ref = new WeakObjectRef (maint_btn);

            graph.notify["commit-count"].connect (() => {
                var r = rev_ref.get_obj () as Gtk.Revealer;
                var s = sess_ref.get_obj () as RepositorySession;
                var g = g_ref.get_obj () as GraphPanelViewModel;
                if (r == null || s == null || g == null) {
                    return;
                }
                if (!s.info.has_commit_graph && g.commit_count >= COMMIT_THRESHOLD
                    && !dismissed_repos.contains (s.repo_key)) {
                    r.set_visible (true);
                    r.set_reveal_child (true);
                }
            });

            write_btn.clicked.connect (() => {
                run_write_cg.begin (sess_ref, rev_ref, lbl_ref, wbtn_ref, mbtn_ref);
            });
            maint_btn.clicked.connect (() => {
                run_maint_start.begin (sess_ref, rev_ref);
            });
            dismiss_btn.clicked.connect (() => {
                var s = sess_ref.get_obj () as RepositorySession;
                var r = rev_ref.get_obj () as Gtk.Revealer;
                if (s != null) {
                    dismissed_repos.add (s.repo_key);
                }
                if (r != null) {
                    r.set_reveal_child (false);
                    r.set_visible (false);
                }
            });
        }

        private static async void run_write_cg (
            WeakObjectRef sess_ref,
            WeakObjectRef rev_ref,
            WeakObjectRef lbl_ref,
            WeakObjectRef wbtn_ref,
            WeakObjectRef mbtn_ref
        ) {
            var s = sess_ref.get_obj () as RepositorySession;
            if (s == null || s.operations == null) {
                return;
            }
            var wb = wbtn_ref.get_obj () as Gtk.Button;
            if (wb != null) {
                wb.set_sensitive (false);
            }
            var out = yield s.operations.write_commit_graph ();
            if (out.ok) {
                var l = lbl_ref.get_obj () as Gtk.Label;
                var mb = mbtn_ref.get_obj () as Gtk.Button;
                if (wb != null) {
                    wb.set_visible (false);
                }
                if (l != null) {
                    l.set_text (_("Commit-graph written. Keep it up to date in the background?"));
                }
                if (mb != null) {
                    mb.set_visible (true);
                }
                dismissed_repos.add (s.repo_key);
            } else {
                if (wb != null) {
                    wb.set_sensitive (true);
                }
            }
        }

        private static async void run_maint_start (WeakObjectRef sess_ref, WeakObjectRef rev_ref) {
            var s = sess_ref.get_obj () as RepositorySession;
            if (s == null || s.operations == null) {
                return;
            }
            yield s.operations.start_maintenance ();
            var r = rev_ref.get_obj () as Gtk.Revealer;
            if (r != null) {
                r.set_reveal_child (false);
                r.set_visible (false);
            }
        }
    }
}
