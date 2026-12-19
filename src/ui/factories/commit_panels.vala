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
                                 Gtk.Box? header, Gtk.ListView? files_list, Gtk.SearchEntry? files_filter,
                                 bool files_with_state = true, NoGit.Core.Commit? initial_override = null,
                                 Gtk.Label? files_hidden_label = null) {
            bind_links (graph, details, files, changes, initial_override);
            if (header != null) {
                bind_details_header (details, header);
            }
            bind_files (files, files_list, files_filter, null, files_hidden_label, files_with_state);
        }

        public static void bind_links (GraphPanelViewModel graph, CommitDetailsViewModel details,
                                       FilesPanelViewModel files, ChangesPanelViewModel changes,
                                       NoGit.Core.Commit? initial_override = null) {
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

        public static void bind_files (
            FilesPanelViewModel files,
            Gtk.ListView? files_list,
            Gtk.SearchEntry? files_filter,
            Gtk.Label? files_count_label = null,
            Gtk.Label? files_hidden_label = null,
            bool with_state = false
        ) {
            if (files_list != null) {
                bind_files_list (files_list, files, with_state);
            }
            if (files_filter != null) {
                var f_ref = new WeakObjectRef (files);
                files_filter.search_changed.connect ((e) => {
                    var f = f_ref.get_obj () as FilesPanelViewModel;
                    if (f != null) {
                        f.filter_text = e.get_text ();
                    }
                });
            }
            if (files_count_label != null) {
                files.bind_property ("total-count", files_count_label, "label",
                                     GLib.BindingFlags.SYNC_CREATE, files_count_text);
            }
            if (files_hidden_label != null) {
                files.bind_property ("hidden-text", files_hidden_label, "label", GLib.BindingFlags.SYNC_CREATE);
                files.bind_property ("hidden-text", files_hidden_label, "visible",
                                     GLib.BindingFlags.SYNC_CREATE, not_empty);
            }
        }

        public static void bind_details_header (CommitDetailsViewModel details, Gtk.Box? header) {
            if (header == null) {
                return;
            }
            var header_ref = new WeakObjectRef (header);
            var d_ref = new WeakObjectRef (details);
            details.header_changed.connect (() => {
                render_header (header_ref.get_obj () as Gtk.Box, d_ref.get_obj () as CommitDetailsViewModel);
            });
            if (details.has_commit || details.is_working_tree) {
                render_header (header, details);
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
            /* TRANSLATORS: %s is a short commit SHA. */
            Widgets.populate_commit_header_values (box, d.initials, _("Commit %s").printf (d.short_id),
                                                   "by %s · %s".printf (d.author, d.date_text),
                                                   d.parents_text, d.message);
        }

        private static void bind_files_list (Gtk.ListView list, FilesPanelViewModel files, bool with_state) {
            Widgets.disable_horizontal_scroll (list);
            var sel = new Gtk.SingleSelection (files.files);
            sel.autoselect = false;
            sel.can_unselect = true;

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = new Widgets.FileRowSlot (74, with_state ? 22 : -1, -1, with_state, false, false);
                Widgets.attach_file_row_slot (item, slot);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = Widgets.file_row_slot_of (item);
                var row = item.get_item () as FileRow;
                if (slot != null && row != null) {
                    slot.bind_values (
                        row.name,
                        row.state_text,
                        row.relative_dir,
                        row.is_submodule ? "sg-submodule-symbolic" : null,
                        row.position % 2 == 1,
                        row.is_out_of_sync
                    );
                }
            });
            list.set_factory (factory);
            list.set_model (sel);

            var f_ref = new WeakObjectRef (files);
            var sel_ref = new WeakObjectRef (sel);
            sel.notify["selected"].connect (() => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                if (f == null || s == null) {
                    return;
                }
                uint pos = s.get_selected ();
                if (pos != Gtk.INVALID_LIST_POSITION && pos < f.files.get_n_items ()) {
                    var item = f.files.get_item (pos) as FileRow;
                    if (item != null && item != f.selected) {
                        f.selected = item;
                    }
                }
            });
            // The view model picks the selection after replacing the rows: follow it.
            files.notify["selected"].connect (() => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                if (f == null || s == null) {
                    return;
                }
                if (f.selected == null) {
                    s.set_selected (Gtk.INVALID_LIST_POSITION);
                    return;
                }
                uint pos = 0;
                if (f.selected.position < f.files.get_n_items ()
                    && f.files.get_item (f.selected.position) == f.selected) {
                    pos = f.selected.position;
                    if (s.get_selected () != pos) {
                        s.set_selected (pos);
                    }
                } else if (f.files.find (f.selected, out pos) && s.get_selected () != pos) {
                    s.set_selected (pos);
                }
            });
            // Large lists stream in after a replace: the view model may already have selected a
            // row (FileRowStore.target_row) that only becomes visible a few idle ticks later.
            files.files.items_changed.connect ((position, removed, added) => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                if (f == null || s == null || f.selected == null || added == 0) {
                    return;
                }
                uint p = f.selected.position;
                if (p >= position && p < position + added && p < f.files.get_n_items ()
                    && f.files.get_item (p) == f.selected && s.get_selected () != p) {
                    s.set_selected (p);
                }
            });
            if (files.selected != null) {
                uint pos = 0;
                if (files.files.find (files.selected, out pos)) {
                    sel.set_selected (pos);
                }
            }
            list.set_single_click_activate (false);
            var list_ref = new WeakObjectRef (list);
            list.activate.connect ((pos) => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var lv = list_ref.get_obj () as Gtk.ListView;
                if (f == null || lv == null || pos >= f.files.get_n_items ()) {
                    return;
                }
                var row = f.files.get_item (pos) as FileRow;
                if (row == null || row.is_submodule) {
                    return;
                }
                var win = lv.get_root () as Gtk.Window;
                if (win == null) {
                    return;
                }
                if (row.working_row != null) {
                    ToolActions.open (win, "compare", new FileTarget.from_working_row (row.working_row));
                } else if (f.commit_oid != null) {
                    ToolActions.open (win, "compare", new FileTarget.from_file_row (f.commit_oid, row));
                }
            });
        }

        private static bool files_count_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            uint n = src.get_uint ();
            dst.set_string (ngettext ("%u file", "%u files", n).printf (n));
            return true;
        }

        private static bool not_empty (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            unowned string? text = src.get_string ();
            dst.set_boolean (text != null && text != "");
            return true;
        }
    }
}
