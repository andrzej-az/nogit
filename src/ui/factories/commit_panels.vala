using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Selection flow shared by windows with a commit graph: graph row → commit details (header,
     * message, files) → selected file → its diff. Each step is a view model; this only forwards
     * changes and renders. Static; closures hold widgets and view models weakly.
     */
    public class CommitPanels : GLib.Object {

        public static void bind (GraphPanelViewModel graph, CommitDetailsViewModel details,
                                 FilesPanelViewModel files, ChangesPanelViewModel changes,
                                 Gtk.Box? header, Gtk.ListBox? files_list, Gtk.SearchEntry? files_filter,
                                 bool files_with_state = true, NoGit.Core.Commit? initial_override = null,
                                 Gtk.Label? files_hidden_label = null) {
            var g_ref = new WeakObjectRef (graph);
            var d_ref = new WeakObjectRef (details);
            var f_ref = new WeakObjectRef (files);
            var c_ref = new WeakObjectRef (changes);

            if (initial_override != null && graph.selected_index < 0) {
                details.set_data<bool> ("nogit-keep-override", true);
            }
            graph.notify["selected-index"].connect (() => {
                var g = g_ref.get_obj () as GraphPanelViewModel;
                var d = d_ref.get_obj () as CommitDetailsViewModel;
                var f = f_ref.get_obj () as FilesPanelViewModel;
                if (g != null && d != null && f != null) {
                    if (d.get_data<bool> ("nogit-keep-override")) {
                        // First graph auto-selection after load must not clobber explicit inspect commit.
                        d.set_data<bool> ("nogit-keep-override", false);
                        return;
                    }
                    apply_graph_selection (g, d, f, false);
                }
            });
            graph.working_tree_changed.connect (() => {
                var g = g_ref.get_obj () as GraphPanelViewModel;
                var d = d_ref.get_obj () as CommitDetailsViewModel;
                var f = f_ref.get_obj () as FilesPanelViewModel;
                if (g != null && d != null && f != null && g.selected_is_working_tree
                    && !d.get_data<bool> ("nogit-keep-override")) {
                    d.show_working_tree (g.session.status, g.session.head);
                    f.show_working_status (g.session.status, g.scope_path);
                }
            });
            details.notify["details"].connect (() => {
                var d = d_ref.get_obj () as CommitDetailsViewModel;
                var f = f_ref.get_obj () as FilesPanelViewModel;
                if (d != null && f != null && !d.is_working_tree) {
                    if (d.details != null) {
                        f.show_changes (d.details.commit.oid, d.details.changes);
                    } else {
                        f.show_changes (null, null);
                    }
                }
            });
            files.notify["selected"].connect (() => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var c = c_ref.get_obj () as ChangesPanelViewModel;
                if (f != null && c != null) {
                    if (f.selected != null && f.selected.working_row != null) {
                        c.show_working_file (f.selected.working_row);
                    } else {
                        c.show_file (f.commit_oid, f.selected);
                    }
                }
            });

            if (header != null) {
                var header_ref = new WeakObjectRef (header);
                details.header_changed.connect (() => {
                    render_header (header_ref.get_obj () as Gtk.Box, d_ref.get_obj () as CommitDetailsViewModel);
                });
            }
            if (files_list != null) {
                bind_files_list (files_list, files, files_with_state);
            }
            if (files_filter != null) {
                files_filter.search_changed.connect ((e) => {
                    var f = f_ref.get_obj () as FilesPanelViewModel;
                    if (f != null) {
                        f.filter_text = e.get_text ();
                    }
                });
            }
            if (files_hidden_label != null) {
                files.bind_property ("hidden-text", files_hidden_label, "label", GLib.BindingFlags.SYNC_CREATE);
                files.bind_property ("hidden-text", files_hidden_label, "visible", GLib.BindingFlags.SYNC_CREATE, not_empty);
            }

            if (initial_override != null) {
                details.show_commit (initial_override, true);
            } else {
                if (graph.selected_is_working_tree || graph.selected_commit != null) {
                    apply_graph_selection (graph, details, files, true);
                }
                // The graph may still be loading: show its first selection without the debounce.
                first_selection_immediate (graph, details, files);
            }
        }

        private static void apply_graph_selection (
            GraphPanelViewModel g,
            CommitDetailsViewModel d,
            FilesPanelViewModel f,
            bool immediate
        ) {
            if (g.selected_is_working_tree) {
                d.show_working_tree (g.session.status, g.session.head);
                f.show_working_status (g.session.status, g.scope_path);
            } else {
                if (f.is_working_tree) {
                    f.show_changes (null, null);
                }
                d.show_commit (g.selected_commit, immediate);
            }
        }

        private static void first_selection_immediate (
            GraphPanelViewModel graph,
            CommitDetailsViewModel details,
            FilesPanelViewModel files
        ) {
            if (details.has_commit || details.is_working_tree) {
                return;
            }
            var g_ref = new WeakObjectRef (graph);
            var d_ref = new WeakObjectRef (details);
            var f_ref = new WeakObjectRef (files);
            ulong handler = 0;
            handler = graph.notify["selected-index"].connect (() => {
                var g = g_ref.get_obj () as GraphPanelViewModel;
                var d = d_ref.get_obj () as CommitDetailsViewModel;
                var f = f_ref.get_obj () as FilesPanelViewModel;
                if (g != null && d != null && f != null && (g.selected_commit != null || g.selected_is_working_tree)) {
                    apply_graph_selection (g, d, f, true);
                    g.disconnect (handler);
                }
            });
        }

        private static void render_header (Gtk.Box? box, CommitDetailsViewModel? d) {
            if (box == null || d == null) {
                return;
            }
            if (d.is_working_tree) {
                Widgets.populate_commit_header_values (box, "WT", d.subject, d.parents_text, "", d.message);
                return;
            }
            if (!d.has_commit) {
                Widgets.clear_box (box);
                return;
            }
            Widgets.populate_commit_header_values (box, d.initials, "Commit %s".printf (d.short_id),
                                                   "by %s · %s".printf (d.author, d.date_text),
                                                   d.parents_text, d.message);
        }

        private static void bind_files_list (Gtk.ListBox list, FilesPanelViewModel files, bool with_state) {
            var f_ref = new WeakObjectRef (files);
            var l_ref = new WeakObjectRef (list);
            var mirror = new ChunkedListMirror (
                files.files, list, typeof (FileRow),
                ChunkedListMirror.DEFAULT_CHUNK_ROWS, ChunkedListMirror.DEFAULT_MAX_ROWS,
                (start, end) => {
                    var f = f_ref.get_obj () as FilesPanelViewModel;
                    var l = l_ref.get_obj () as Gtk.ListBox;
                    if (f == null || l == null || f.selected == null) {
                        return;
                    }
                    var m = l.get_data<ChunkedListMirror> ("nogit-files-mirror");
                    if (m == null) {
                        return;
                    }
                    uint pos = 0;
                    if (m.ui_model.find (f.selected, out pos) && pos >= start && pos < end) {
                        Widgets.select_row (l, (int) pos);
                    }
                }
            );
            list.set_data<ChunkedListMirror> ("nogit-files-mirror", mirror);
            list.bind_model (mirror.ui_model, with_state ? (Gtk.ListBoxCreateWidgetFunc) create_file_row
                                                          : (Gtk.ListBoxCreateWidgetFunc) create_compact_file_row);
            var ui_ref = new WeakObjectRef (mirror.ui_model);
            list.row_selected.connect ((row) => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var m = ui_ref.get_obj () as GLib.ListStore;
                if (f != null && m != null && row != null) {
                    var item = m.get_item ((uint) row.get_index ()) as FileRow;
                    if (item != null && item != f.selected) {
                        f.selected = item;
                    }
                }
            });
            // The view model picks the selection after replacing the rows: follow it.
            files.notify["selected"].connect (() => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var l = l_ref.get_obj () as Gtk.ListBox;
                var m = ui_ref.get_obj () as GLib.ListStore;
                uint pos = 0;
                if (f != null && l != null && m != null && f.selected != null && m.find (f.selected, out pos)) {
                    var current = l.get_selected_row ();
                    if (current == null || current.get_index () != (int) pos) {
                        Widgets.select_row (l, (int) pos);
                    }
                }
            });
        }

        private static bool not_empty (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            unowned string? text = src.get_string ();
            dst.set_boolean (text != null && text != "");
            return true;
        }

        private static Gtk.Widget create_file_row (GLib.Object obj) {
            var f = (FileRow) obj;
            return Widgets.make_file_row (new NoGit.Fixtures.FileEntry (f.name, f.state_text, f.relative_dir, f.path),
                                          74, 22, -1, true, false, false, f.position % 2 == 1);
        }

        /* Name and directory only (Standard window History mode). */
        private static Gtk.Widget create_compact_file_row (GLib.Object obj) {
            var f = (FileRow) obj;
            return Widgets.make_file_row (new NoGit.Fixtures.FileEntry (f.name, f.state_text, f.relative_dir, f.path),
                                          74, -1, -1, false, false, false, f.position % 2 == 1);
        }
    }
}
