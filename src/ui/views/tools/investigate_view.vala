using NoGit.Core;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Investigate window: annotated blame with interactive line-range selection,
     * breadcrumb navigation, origin candidates list (line-history + similarity search),
     * comparison diff, and 5 switchable perspectives.
     */
    public class InvestigateView : View {
        public InvestigateViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new InvestigateViewModel (
                context.session,
                context.services.settings,
                context.target
            );
            install_actions (window, repo_actions, view_actions, view_model, context.session);
            bind (builder, window, view_model, context.session);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void install_actions (
            Gtk.Window window,
            GLib.SimpleActionGroup repo_group,
            GLib.SimpleActionGroup view_group,
            InvestigateViewModel vm,
            NoGit.Services.RepositorySession session
        ) {
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            var sess_ref = new WeakObjectRef (session);

            var open_act = new GLib.SimpleAction ("open", null);
            open_act.activate.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as InvestigateViewModel;
                var s = sess_ref.get_obj () as NoGit.Services.RepositorySession;
                if (w != null && v != null && s != null) {
                    open_file_chooser (w, v, s);
                }
            });
            view_group.add_action (open_act);

            var reload_act = new GLib.SimpleAction ("reload", null);
            reload_act.activate.connect (() => {
                var v = vm_ref.get_obj () as InvestigateViewModel;
                if (v != null && v.path != "") {
                    v.open_target (new FileTarget (v.path, null, v.current_commit, false, false, v.selected_start_line, v.selected_end_line));
                }
            });
            view_group.add_action (reload_act);

            var deeper_act = new GLib.SimpleAction ("blame_deeper", null);
            deeper_act.activate.connect (() => {
                var v = vm_ref.get_obj () as InvestigateViewModel;
                if (v != null) {
                    v.go_deeper ();
                }
            });
            view_group.add_action (deeper_act);

            var back_act = new GLib.SimpleAction ("back", null);
            back_act.activate.connect (() => {
                var v = vm_ref.get_obj () as InvestigateViewModel;
                if (v != null) {
                    v.go_back ();
                }
            });
            view_group.add_action (back_act);

            var follow_act = new GLib.SimpleAction ("follow_renames", null);
            follow_act.activate.connect (() => {
                var v = vm_ref.get_obj () as InvestigateViewModel;
                if (v != null) {
                    v.follow_renames = !v.follow_renames;
                }
            });
            view_group.add_action (follow_act);

            var ws_act = new GLib.SimpleAction ("ignore_ws", null);
            ws_act.activate.connect (() => {
                var v = vm_ref.get_obj () as InvestigateViewModel;
                if (v != null) {
                    v.ignore_whitespace = !v.ignore_whitespace;
                }
            });
            view_group.add_action (ws_act);

            var persps = new Gee.HashMap<string, InvestigatePerspective> ();
            persps["persp_blame"] = InvestigatePerspective.BLAME;
            persps["persp_blame_origins"] = InvestigatePerspective.BLAME_ORIGINS;
            persps["persp_origins"] = InvestigatePerspective.ORIGINS;
            persps["persp_diff"] = InvestigatePerspective.DIFF;
            persps["persp_log"] = InvestigatePerspective.LOG;
            foreach (var ent in persps.entries) {
                var act = new GLib.SimpleAction (ent.key, null);
                InvestigatePerspective p = ent.value;
                act.activate.connect (() => {
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (v != null) {
                        v.perspective = p;
                    }
                });
                view_group.add_action (act);
            }

            if (repo_group.lookup_action ("copy_sha") == null) {
                var copy_act = new GLib.SimpleAction ("copy_sha", null);
                copy_act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (w != null && v != null) {
                        Oid? oid = (v.selected_hit != null) ? v.selected_hit.commit.oid : v.current_commit;
                        if (oid != null) {
                            w.get_clipboard ().set_text (oid.hex);
                        }
                    }
                });
                repo_group.add_action (copy_act);
            }

            if (repo_group.lookup_action ("open_blame") == null) {
                var ob_act = new GLib.SimpleAction ("open_blame", null);
                ob_act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (w != null && v != null && v.path != "") {
                        ToolActions.open (w, "blame", new FileTarget (v.path, null, v.current_commit));
                    }
                });
                repo_group.add_action (ob_act);
            }
        }

        private static void bind (
            Gtk.Builder builder,
            Gtk.Window window,
            InvestigateViewModel vm,
            NoGit.Services.RepositorySession session
        ) {
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            var sess_ref = new WeakObjectRef (session);
            var builder_ref = new WeakObjectRef (builder);

            // Bind window/header/status text properties cleanly.
            vm.bind_property ("window-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
            CompareEditorView.bind_text (builder, "investigate_header_title_label", vm, "window-title");
            CompareEditorView.bind_text (builder, "investigate_blame_title_label", vm, "blame-title");
            CompareEditorView.bind_text (builder, "investigate_blame_rev_pill", vm, "revision-label");
            CompareEditorView.bind_text (builder, "investigate_selection_badge", vm, "selection-badge-text");
            CompareEditorView.bind_text (builder, "investigate_breadcrumb_label", vm, "breadcrumb-text");
            CompareEditorView.bind_text (builder, "investigate_summary_badge", vm, "summary-badge-text");
            CompareEditorView.bind_text (builder, "investigate_matches_count_label", vm, "matches-count-text");
            CompareEditorView.bind_text (builder, "investigate_diff_subtitle_label", vm, "diff-subtitle");
            CompareEditorView.bind_text (builder, "investigate_diff_sim_badge", vm, "diff-sim-badge");
            CompareEditorView.bind_text (builder, "investigate_status_label", vm, "status-text");
            CompareEditorView.bind_text (builder, "investigate_status_detail_label", vm, "status-detail-text");
            CompareEditorView.bind_text (builder, "investigate_status_origin_label", vm, "status-origin-text");

            // Toolbar buttons & toggles.
            var open_btn = builder.get_object ("investigate_open_btn") as Gtk.Button;
            if (open_btn != null) {
                open_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    var s = sess_ref.get_obj () as NoGit.Services.RepositorySession;
                    if (w != null && v != null && s != null) {
                        open_file_chooser (w, v, s);
                    }
                });
            }

            var deeper_btn = builder.get_object ("investigate_deeper_btn") as Gtk.Button;
            if (deeper_btn != null) {
                vm.bind_property ("can-go-deeper", deeper_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                deeper_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (v != null) {
                        v.go_deeper ();
                    }
                });
            }

            var back_btn = builder.get_object ("investigate_back_btn") as Gtk.Button;
            if (back_btn != null) {
                vm.bind_property ("can-go-back", back_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                back_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (v != null) {
                        v.go_back ();
                    }
                });
            }

            var follow_btn = builder.get_object ("investigate_follow_renames_btn") as Gtk.ToggleButton;
            if (follow_btn != null) {
                vm.bind_property ("follow-renames", follow_btn, "active", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            var ws_btn = builder.get_object ("investigate_ignore_ws_btn") as Gtk.ToggleButton;
            if (ws_btn != null) {
                vm.bind_property ("ignore-whitespace", ws_btn, "active", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }

            // Perspective tabs.
            bind_persp_button (builder, "investigate_persp_blame", vm_ref, InvestigatePerspective.BLAME);
            bind_persp_button (builder, "investigate_persp_blame_origins", vm_ref, InvestigatePerspective.BLAME_ORIGINS);
            bind_persp_button (builder, "investigate_persp_origins", vm_ref, InvestigatePerspective.ORIGINS);
            bind_persp_button (builder, "investigate_persp_diff", vm_ref, InvestigatePerspective.DIFF);
            bind_persp_button (builder, "investigate_persp_log", vm_ref, InvestigatePerspective.LOG);

            vm.notify["perspective"].connect (() => {
                var b = builder_ref.get_obj () as Gtk.Builder;
                var v = vm_ref.get_obj () as InvestigateViewModel;
                if (b != null && v != null) {
                    apply_perspective (b, v.perspective);
                }
            });
            apply_perspective (builder, vm.perspective);

            // Nav canvas.
            var nav_canvas = builder.get_object ("investigate_nav_canvas") as Gtk.DrawingArea;
            if (nav_canvas != null) {
                var canvas_ref = new WeakObjectRef (nav_canvas);
                Widgets.bind_drawing_area (builder, "investigate_nav_canvas", (a, cr, w, h) => {
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    var graph_commits = build_nav_graph_commits (v);
                    Renderers.draw_commit_graph (a, cr, w, h, graph_commits);
                });
                vm.nav_changed.connect (() => {
                    var c = canvas_ref.get_obj () as Gtk.DrawingArea;
                    if (c != null) {
                        c.queue_draw ();
                    }
                });
            }

            // Blame view + interactive line/range click-or-drag selection.
            var blame_view = builder.get_object ("investigate_blame_view") as Gtk.TextView;
            if (blame_view != null) {
                var bv_ref = new WeakObjectRef (blame_view);
                render_blame (blame_view, vm);
                vm.blame_changed.connect (() => {
                    render_blame (bv_ref.get_obj () as Gtk.TextView, vm_ref.get_obj () as InvestigateViewModel);
                });
                vm.notify["selected-start-line"].connect (() => {
                    highlight_selected_lines (bv_ref.get_obj () as Gtk.TextView, vm_ref.get_obj () as InvestigateViewModel);
                });
                vm.notify["selected-end-line"].connect (() => {
                    highlight_selected_lines (bv_ref.get_obj () as Gtk.TextView, vm_ref.get_obj () as InvestigateViewModel);
                });

                var click = new Gtk.GestureClick ();
                click.released.connect (() => {
                    sync_selection_from_textview (bv_ref.get_obj () as Gtk.TextView, vm_ref.get_obj () as InvestigateViewModel);
                });
                blame_view.add_controller (click);

                var keys = new Gtk.EventControllerKey ();
                keys.key_released.connect ((kv, kc, state) => {
                    sync_selection_from_textview (bv_ref.get_obj () as Gtk.TextView, vm_ref.get_obj () as InvestigateViewModel);
                });
                blame_view.add_controller (keys);
            }

            // Origin candidates ListBox.
            var cand_list = builder.get_object ("investigate_candidates_list") as Gtk.ListBox;
            if (cand_list != null) {
                Widgets.disable_horizontal_scroll (cand_list);
                cand_list.bind_model (vm.hits, create_hit_row);
                cand_list.row_selected.connect ((row) => {
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (v != null) {
                        v.select_hit (row != null ? row.get_index () : -1);
                    }
                });
                cand_list.row_activated.connect ((row) => {
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (v != null && row != null) {
                        v.select_hit (row.get_index ());
                        v.go_deeper ();
                    }
                });
                var list_ref = new WeakObjectRef (cand_list);
                vm.notify["selected-hit-index"].connect (() => {
                    var l = list_ref.get_obj () as Gtk.ListBox;
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (l != null && v != null && v.selected_hit_index >= 0) {
                        var row = l.get_row_at_index (v.selected_hit_index);
                        if (row != null && l.get_selected_row () != row) {
                            l.select_row (row);
                        }
                    }
                });
            }

            // Comparison Diff view.
            var diff_view = builder.get_object ("investigate_diff_view") as Gtk.TextView;
            if (diff_view != null) {
                var dv_ref = new WeakObjectRef (diff_view);
                Widgets.populate_unified_diff_view (diff_view, vm.diff_text);
                vm.notify["diff-text"].connect (() => {
                    var dv = dv_ref.get_obj () as Gtk.TextView;
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (dv != null && v != null) {
                        Widgets.populate_unified_diff_view (dv, v.diff_text);
                    }
                });
            }
        }

        private static void bind_persp_button (
            Gtk.Builder builder,
            string id,
            WeakObjectRef vm_ref,
            InvestigatePerspective p
        ) {
            var btn = builder.get_object (id) as Gtk.ToggleButton;
            if (btn == null) {
                return;
            }
            var btn_ref = new WeakObjectRef (btn);
            btn.toggled.connect ((b) => {
                var v = vm_ref.get_obj () as InvestigateViewModel;
                if (v != null && b.get_active () && v.perspective != p) {
                    v.perspective = p;
                }
            });
            var v0 = vm_ref.get_obj () as InvestigateViewModel;
            if (v0 != null) {
                btn.set_active (v0.perspective == p);
                v0.notify["perspective"].connect (() => {
                    var bt = btn_ref.get_obj () as Gtk.ToggleButton;
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    if (bt != null && v != null && v.perspective == p && !bt.get_active ()) {
                        bt.set_active (true);
                    }
                });
            }
        }

        private static void apply_perspective (Gtk.Builder builder, InvestigatePerspective p) {
            set_visible (builder, "investigate_persp_blame", true);
            var blame_pane = builder.get_object ("investigate_blame_pane") as Gtk.Widget;
            var cand_pane = builder.get_object ("investigate_candidates_pane") as Gtk.Widget;
            var diff_pane = builder.get_object ("investigate_diff_pane") as Gtk.Widget;
            var nav_pane = builder.get_object ("investigate_nav_pane") as Gtk.Widget;
            var bottom_hp = builder.get_object ("investigate_bottom_hpaned") as Gtk.Widget;

            bool show_nav = true;
            bool show_blame = (p == InvestigatePerspective.BLAME || p == InvestigatePerspective.BLAME_ORIGINS);
            bool show_cands = (p == InvestigatePerspective.BLAME_ORIGINS || p == InvestigatePerspective.ORIGINS || p == InvestigatePerspective.LOG);
            bool show_diff = (p == InvestigatePerspective.BLAME_ORIGINS || p == InvestigatePerspective.ORIGINS || p == InvestigatePerspective.DIFF);

            if (nav_pane != null) nav_pane.set_visible (show_nav);
            if (blame_pane != null) blame_pane.set_visible (show_blame);
            if (cand_pane != null) cand_pane.set_visible (show_cands);
            if (diff_pane != null) diff_pane.set_visible (show_diff);
            if (bottom_hp != null) bottom_hp.set_visible (show_cands || show_diff);
        }

        private static void set_visible (Gtk.Builder builder, string id, bool visible) {
            var w = builder.get_object (id) as Gtk.Widget;
            if (w != null) {
                w.set_visible (visible);
            }
        }

        private static void open_file_chooser (
            Gtk.Window window,
            InvestigateViewModel vm,
            NoGit.Services.RepositorySession session
        ) {
            var dlg = new Gtk.FileDialog ();
            dlg.title = _("Investigate File");
            if (session.info.work_tree != null) {
                dlg.initial_folder = session.info.work_tree;
            }
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            var sess_ref = new WeakObjectRef (session);
            dlg.open.begin (window, null, (obj, res) => {
                try {
                    var picked = dlg.open.end (res);
                    var v = vm_ref.get_obj () as InvestigateViewModel;
                    var s = sess_ref.get_obj () as NoGit.Services.RepositorySession;
                    var w = win_ref.get_window ();
                    if (picked != null && v != null && s != null) {
                        string? rel = (s.info.work_tree != null) ? s.info.work_tree.get_relative_path (picked) : null;
                        if (rel != null && rel != "") {
                            v.open_target (new FileTarget (rel));
                        } else if (w != null) {
                            Confirm.inform.begin (w, _("Investigate"), _("Please pick a file inside the current repository."));
                        }
                    }
                } catch (GLib.Error e) {
                    // User dismissed dialog.
                }
            });
        }

        private static void render_blame (Gtk.TextView? view, InvestigateViewModel? vm) {
            if (view == null || vm == null) {
                return;
            }
            var buf = view.get_buffer ();
            var data = vm.current_blame;
            if (data == null || data.lines.length == 0) {
                buf.set_text (_("No file content available."), -1);
                return;
            }

            var sb = new GLib.StringBuilder ();
            var blame = data.blame;
            for (int i = 0; i < data.lines.length; i++) {
                int line_no = i + 1;
                string sha = "--------";
                string author = "";
                string when = "";
                if (blame != null) {
                    var h = InvestigateViewModel.hunk_for_line (blame, line_no);
                    if (h != null) {
                        bool uncommitted = h.commit.oid.hex.has_prefix ("0000000000");
                        sha = uncommitted ? "working " : h.commit.oid.short_hex (8);
                        author = uncommitted ? "Not committed" : h.commit.author.name;
                        when = Format.relative_date (h.commit.author.when);
                    }
                }
                if (author.length > 14) {
                    author = author.substring (0, 14);
                }
                sb.append_printf ("%-8s  %-14s  %-10s | %4d  %s", sha, author, when, line_no, data.lines[i]);
                if (i + 1 < data.lines.length) {
                    sb.append_c ('\n');
                }
            }
            buf.set_text (sb.str, -1);
            highlight_selected_lines (view, vm);
        }

        private static void highlight_selected_lines (Gtk.TextView? view, InvestigateViewModel? vm) {
            if (view == null || vm == null) {
                return;
            }
            var buf = view.get_buffer ();
            var table = buf.get_tag_table ();
            var t = table.lookup ("investigate-sel");
            if (t == null) {
                t = new Gtk.TextTag ("investigate-sel");
                var rgba = Gdk.RGBA ();
                rgba.parse ("rgba(88, 166, 255, 0.22)");
                t.paragraph_background_rgba = rgba;
                t.weight = Pango.Weight.SEMIBOLD;
                table.add (t);
            }
            Gtk.TextIter bs;
            Gtk.TextIter be;
            buf.get_bounds (out bs, out be);
            buf.remove_tag (t, bs, be);

            int s_line = vm.selected_start_line - 1;
            int e_line = vm.selected_end_line - 1;
            if (s_line < 0 || e_line < s_line) {
                return;
            }
            int line_cnt = buf.get_line_count ();
            if (s_line >= line_cnt) {
                return;
            }
            e_line = int.min (e_line, line_cnt - 1);
            Gtk.TextIter ls;
            Gtk.TextIter le;
            buf.get_iter_at_line (out ls, s_line);
            buf.get_iter_at_line (out le, e_line);
            if (!le.ends_line ()) {
                le.forward_to_line_end ();
            }
            buf.apply_tag (t, ls, le);
        }

        private static void sync_selection_from_textview (Gtk.TextView? view, InvestigateViewModel? vm) {
            if (view == null || vm == null || vm.current_blame == null || vm.current_blame.lines.length == 0) {
                return;
            }
            var buf = view.get_buffer ();
            Gtk.TextIter s;
            Gtk.TextIter e;
            if (buf.get_selection_bounds (out s, out e)) {
                int l1 = s.get_line () + 1;
                int l2 = e.get_line () + 1;
                if (e.starts_line () && l2 > l1) {
                    l2--;
                }
                vm.select_lines (l1, l2);
            } else {
                var mark = buf.get_insert ();
                Gtk.TextIter cur;
                buf.get_iter_at_mark (out cur, mark);
                int line = cur.get_line () + 1;
                vm.select_lines (line, line);
            }
        }

        private static Gtk.Widget create_hit_row (GLib.Object obj) {
            var hit = (InvestigateHit) obj;
            var row = new Gtk.ListBoxRow ();
            var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 3);
            var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            int pct = ((int) (hit.similarity * 100.0 + 0.5)).clamp (0, 100);
            string sim_css = (pct >= 90)
                ? "sg-badge-pass"
                : ((pct >= 60) ? "sg-badge-ahead" : "sg-pill-remote");
            top.append (Widgets.make_pill ("%d%%".printf (pct), sim_css));
            top.append (Widgets.make_pill (hit.commit.oid.short_hex (8), pct >= 90 ? "sg-pill-local" : "sg-pill-remote"));
            top.append (Widgets.make_label (hit.path, null, 0.0f, true, Pango.EllipsizeMode.END));
            top.append (Widgets.make_label (Format.relative_date (hit.commit.committer.when), "sg-muted"));
            col.append (top);

            string range_str = (hit.start_line == hit.end_line)
                ? "line %d".printf (hit.start_line)
                : "lines %d–%d".printf (hit.start_line, hit.end_line);
            string sub = "%s · %s · %s".printf (hit.commit.author.name, range_str, hit.commit.subject);
            col.append (Widgets.make_label (
                sub,
                pct >= 90 ? "sg-secondary" : "sg-muted",
                0.0f,
                false,
                Pango.EllipsizeMode.END
            ));
            row.set_child (col);
            return row;
        }

        private static Gee.ArrayList<GraphCommit> build_nav_graph_commits (InvestigateViewModel? vm) {
            var list = new Gee.ArrayList<GraphCommit> ();
            if (vm == null || vm.nav_commits.size == 0) {
                return list;
            }
            for (int i = 0; i < vm.nav_commits.size; i++) {
                var cm = vm.nav_commits.get (i);
                var p_arr = new string[cm.parent_count];
                for (int j = 0; j < cm.parent_count; j++) {
                    p_arr[j] = cm.parents.get (j).short_hex (8);
                }
                string author = cm.author.name;
                string initials = author.length >= 2 ? author.substring (0, 2).up () : author.up ();
                list.add (new GraphCommit (
                    cm.oid.short_hex (8),
                    p_arr,
                    0,
                    i == 0,
                    i == 0,
                    {},
                    null,
                    author,
                    initials,
                    Format.relative_date (cm.committer.when),
                    cm.subject,
                    cm.subject,
                    {}
                ));
            }
            return list;
        }
    }
}
