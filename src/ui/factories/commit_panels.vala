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
            files.notify["selected"].connect (() => { show_selected_file (f_ref, c_ref); });
            files.notify["multi-selected"].connect (() => { show_selected_file (f_ref, c_ref); });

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
            bool with_state = false,
            Gtk.ListView? staged_list = null
        ) {
            if (files_list != null && staged_list != null) {
                bind_split_files_lists (files_list, staged_list, files, with_state);
            } else if (files_list != null) {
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

        /* The Changes panel shows the focused file, and nothing while several files are selected. */
        private static void show_selected_file (WeakObjectRef f_ref, WeakObjectRef c_ref) {
            var f = f_ref.get_obj () as FilesPanelViewModel;
            var c = c_ref.get_obj () as ChangesPanelViewModel;
            if (f == null || c == null) {
                return;
            }
            FileRow? row = f.multi_selected ? null : f.selected;
            if (row != null && row.working_row != null) {
                c.show_working_file (row.working_row);
            } else if (row == null && f.is_working_tree) {
                c.show_working_file (null);
            } else {
                c.show_file (f.commit_oid, row);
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
            // Several files can be selected (Ctrl/Shift+click), as in the Working Tree's lists.
            // Positions are the store's own: the section wrapper only adds the Working Tree /
            // Index (Staged) split for the header rows.
            var sel = new Gtk.MultiSelection (new FileSectionModel (files.files));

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
            bind_section_headers (list, files);

            var f_ref = new WeakObjectRef (files);
            var sel_ref = new WeakObjectRef (sel);
            sel.selection_changed.connect ((position, n_items) => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var s = sel_ref.get_obj () as Gtk.MultiSelection;
                if (f == null || s == null) {
                    return;
                }
                var bs = s.get_selection ();
                var rows = new Gee.ArrayList<FileRow> ();
                for (uint i = 0; i < (uint) bs.get_size (); i++) {
                    var r = f.files.get_item (bs.get_nth (i)) as FileRow;
                    if (r != null) {
                        rows.add (r);
                    }
                }
                if (rows.size == 0) {
                    // Rows being replaced, or the last row unselected: keep the focused file.
                    f.set_selection (rows, null);
                    return;
                }
                // Keep the focused file while it stays selected, else focus the first selected.
                FileRow? focus = (f.selected != null && rows.contains (f.selected)) ? f.selected : rows.get (0);
                f.set_selection (rows, focus);
            });
            // The view model picks the selection after replacing the rows: follow it, unless that
            // row is already part of the list's selection (the list itself focused it).
            files.notify["selected"].connect (() => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var s = sel_ref.get_obj () as Gtk.MultiSelection;
                if (f == null || s == null) {
                    return;
                }
                if (f.selected == null) {
                    s.unselect_all ();
                    return;
                }
                uint pos = 0;
                bool found = false;
                if (f.selected.position < f.files.get_n_items ()
                    && f.files.get_item (f.selected.position) == f.selected) {
                    pos = f.selected.position;
                    found = true;
                } else {
                    found = f.files.find (f.selected, out pos);
                }
                if (found && !s.is_selected (pos)) {
                    s.select_item (pos, true);
                }
            });
            // Large lists stream in after a replace: the view model may already have selected a
            // row (FileRowStore.target_row) that only becomes visible a few idle ticks later.
            files.files.items_changed.connect ((position, removed, added) => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var s = sel_ref.get_obj () as Gtk.MultiSelection;
                if (f == null || s == null || f.selected == null || added == 0) {
                    return;
                }
                uint p = f.selected.position;
                if (p >= position && p < position + added && p < f.files.get_n_items ()
                    && f.files.get_item (p) == f.selected && !s.is_selected (p)) {
                    s.select_item (p, true);
                }
            });
            if (files.selected != null) {
                uint pos = 0;
                if (files.files.find (files.selected, out pos)) {
                    sel.select_item (pos, true);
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

        /**
         * Working tree / index in two lists with their own scrollbars: `list` shows the
         * working-tree rows and `staged_list` the staged ones, both slices of the one
         * {@link FileRowStore} (working-tree rows first). A commit's files are all in `list`.
         * One selection: selecting in one list clears the other. The slices are kept on `list`
         * (see {@link bind_split_chrome}).
         */
        private static void bind_split_files_lists (Gtk.ListView list, Gtk.ListView staged_list,
                                                    FilesPanelViewModel files, bool with_state) {
            var split = new FileSplitSlices (files.files);
            list.set_data<FileSplitSlices> ("nogit-files-split", split);
            var sel_a = new Gtk.MultiSelection (split.unstaged);
            var sel_b = new Gtk.MultiSelection (split.staged);
            Widgets.disable_horizontal_scroll (list);
            Widgets.disable_horizontal_scroll (staged_list);
            list.set_factory (make_files_factory (with_state));
            staged_list.set_factory (make_files_factory (with_state));
            list.set_model (sel_a);
            staged_list.set_model (sel_b);

            var f_ref = new WeakObjectRef (files);
            var a_ref = new WeakObjectRef (sel_a);
            var b_ref = new WeakObjectRef (sel_b);
            var split_ref = new WeakObjectRef (split);
            sel_a.selection_changed.connect (() => {
                on_split_selection_changed (f_ref, a_ref, b_ref);
            });
            sel_b.selection_changed.connect (() => {
                on_split_selection_changed (f_ref, b_ref, a_ref);
            });
            // The view model picks the selection after replacing the rows: follow it, unless
            // that row is already part of a list's selection (the list itself focused it).
            files.notify["selected"].connect (() => {
                follow_split_selection (f_ref, split_ref, a_ref, b_ref, false);
            });
            // Large lists stream in after a replace: the selected row may only show up later.
            // (Connected after the slices, so they already hold the new rows.)
            files.files.items_changed.connect ((position, removed, added) => {
                if (added > 0) {
                    follow_split_selection (f_ref, split_ref, a_ref, b_ref, true);
                }
            });
            follow_split_selection (f_ref, split_ref, a_ref, b_ref, true);
            wire_files_activate (list, files);
            wire_files_activate (staged_list, files);
        }

        private static void on_split_selection_changed (WeakObjectRef f_ref, WeakObjectRef this_ref,
                                                        WeakObjectRef other_ref) {
            var f = f_ref.get_obj () as FilesPanelViewModel;
            var s = this_ref.get_obj () as Gtk.MultiSelection;
            var other = other_ref.get_obj () as Gtk.MultiSelection;
            if (f == null || s == null || other == null || f.get_data<bool> ("nogit-split-syncing")) {
                return;
            }
            var rows = selected_file_rows (s);
            if (rows.size == 0) {
                // Rows being replaced, or the last row unselected: keep the focused file, unless
                // the other list holds the selection (then it stays as it is).
                if (other.get_selection ().is_empty ()) {
                    f.set_selection (rows, null);
                }
                return;
            }
            if (!other.get_selection ().is_empty ()) {
                f.set_data<bool> ("nogit-split-syncing", true);
                other.unselect_all ();
                f.set_data<bool> ("nogit-split-syncing", false);
            }
            // Keep the focused file while it stays selected, else focus the first selected.
            FileRow? focus = (f.selected != null && rows.contains (f.selected)) ? f.selected : rows.get (0);
            f.set_selection (rows, focus);
        }

        private static Gee.List<FileRow> selected_file_rows (Gtk.SelectionModel s) {
            var bs = s.get_selection ();
            var rows = new Gee.ArrayList<FileRow> ();
            for (uint i = 0; i < (uint) bs.get_size (); i++) {
                var r = s.get_item (bs.get_nth (i)) as FileRow;
                if (r != null) {
                    rows.add (r);
                }
            }
            return rows;
        }

        /* Selects the view model's focused file in the list that shows it (only once it is
           shown, with `if_shown`), and clears the other list. */
        private static void follow_split_selection (WeakObjectRef f_ref, WeakObjectRef split_ref,
                                                    WeakObjectRef a_ref, WeakObjectRef b_ref, bool if_shown) {
            var f = f_ref.get_obj () as FilesPanelViewModel;
            var split = split_ref.get_obj () as FileSplitSlices;
            var a = a_ref.get_obj () as Gtk.MultiSelection;
            var b = b_ref.get_obj () as Gtk.MultiSelection;
            if (f == null || split == null || a == null || b == null) {
                return;
            }
            if (f.selected == null) {
                if (!if_shown) {
                    a.unselect_all ();
                    b.unselect_all ();
                }
                return;
            }
            Gtk.MultiSelection? target = null;
            Gtk.MultiSelection? other = null;
            uint pos = 0;
            if (split.locate (f.selected, out pos, out target, a, b)) {
                other = (target == a) ? b : a;
            } else {
                return;   // not shown yet (still streaming in)
            }
            if (target.is_selected (pos)) {
                return;
            }
            f.set_data<bool> ("nogit-split-syncing", true);
            other.unselect_all ();
            f.set_data<bool> ("nogit-split-syncing", false);
            target.select_item (pos, true);
        }

        private static Gtk.SignalListItemFactory make_files_factory (bool with_state) {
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
                        item.get_position () % 2 == 1,
                        row.is_out_of_sync
                    );
                }
            });
            return factory;
        }

        /* Double-click opens the file in the compare editor. */
        private static void wire_files_activate (Gtk.ListView list, FilesPanelViewModel files) {
            list.set_single_click_activate (false);
            var f_ref = new WeakObjectRef (files);
            var list_ref = new WeakObjectRef (list);
            list.activate.connect ((pos) => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var lv = list_ref.get_obj () as Gtk.ListView;
                var model = lv != null ? lv.get_model () : null;
                if (f == null || model == null || pos >= model.get_n_items ()) {
                    return;
                }
                var row = model.get_item (pos) as FileRow;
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

        /**
         * The split Files panel's chrome: for the working tree, the staged pane (only while it
         * has files) with its row count, keeping its share of the height (half until the divider
         * is dragged; see {@link PanedRatio}); for a commit's files, the first list alone.
         */
        public static void bind_split_chrome (FilesPanelViewModel files, Gtk.ListView files_list,
                                              Gtk.Widget? staged_pane, Gtk.Label? staged_count,
                                              Gtk.Paned? paned) {
            var split = files_list.get_data<FileSplitSlices> ("nogit-files-split");
            if (split == null) {
                return;
            }
            var f_ref = new WeakObjectRef (files);
            var split_ref = new WeakObjectRef (split);
            var sp_ref = new WeakObjectRef (staged_pane);
            var sc_ref = new WeakObjectRef (staged_count);
            var paned_ref = new WeakObjectRef (paned);
            files.notify["is-working-tree"].connect (() => {
                apply_split_chrome (f_ref, split_ref, sp_ref, sc_ref, paned_ref);
            });
            split.changed.connect (() => {
                apply_split_chrome (f_ref, split_ref, sp_ref, sc_ref, paned_ref);
            });
            if (paned != null && staged_pane != null) {
                PanedRatio.attach (paned);
            }
            apply_split_chrome (f_ref, split_ref, sp_ref, sc_ref, paned_ref);
        }

        private static void apply_split_chrome (WeakObjectRef f_ref, WeakObjectRef split_ref,
                                                WeakObjectRef sp_ref, WeakObjectRef sc_ref,
                                                WeakObjectRef paned_ref) {
            var f = f_ref.get_obj () as FilesPanelViewModel;
            var split = split_ref.get_obj () as FileSplitSlices;
            if (f == null || split == null) {
                return;
            }
            bool wt = f.is_working_tree;
            var sp = sp_ref.get_obj () as Gtk.Widget;
            var sc = sc_ref.get_obj () as Gtk.Label;
            // Each list only while it has files (to show); the other one then takes the whole
            // height. With nothing at all the (empty) working-tree list stays. A commit's files
            // are all in the working-tree list.
            uint n_unstaged = split.unstaged.get_n_items ();
            uint n_staged = split.staged.get_n_items ();
            bool show_staged = wt && n_staged > 0;
            bool show_unstaged = !wt || n_unstaged > 0 || n_staged == 0;
            var paned = paned_ref.get_obj () as Gtk.Paned;
            var up = paned != null ? paned.get_start_child () : null;
            bool changed = false;
            if (sp != null && sp.get_visible () != show_staged) {
                sp.set_visible (show_staged);
                changed = true;
            }
            if (up != null && up.get_visible () != show_unstaged) {
                up.set_visible (show_unstaged);
                changed = true;
            }
            if (changed) {
                PanedRatio.apply (paned);
            }
            if (sc != null) {
                sc.set_label ("%u".printf (split.staged.get_n_items ()));
            }
        }

        /* Working tree / index: a "Working Tree" header above the unstaged rows and an
           "Index (Staged)" one above the staged rows. A commit's files have no headers. */
        private static void bind_section_headers (Gtk.ListView list, FilesPanelViewModel files) {
            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var header = (Gtk.ListHeader) obj;
                var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                box.add_css_class ("sg-panel-header");
                box.add_css_class ("sg-files-section-header");
                var title = new Gtk.Label (null);
                title.xalign = 0.0f;
                title.add_css_class ("sg-secondary");
                var count = new Gtk.Label (null);
                count.xalign = 0.0f;
                count.add_css_class ("sg-muted");
                box.append (title);
                box.append (count);
                header.set_child (box);
            });
            factory.bind.connect ((f, obj) => {
                var header = (Gtk.ListHeader) obj;
                var box = header.get_child () as Gtk.Box;
                var row = header.get_item () as FileRow;
                if (box == null) {
                    return;
                }
                var title = box.get_first_child () as Gtk.Label;
                var count = title != null ? title.get_next_sibling () as Gtk.Label : null;
                bool staged = row != null && row.working_row != null && row.working_row.staged;
                if (title != null) {
                    title.set_label (staged ? _("Index (Staged)") : _("Working Tree"));
                }
                if (count != null) {
                    count.set_label ("%u".printf (header.get_n_items ()));
                }
            });
            var list_ref = new WeakObjectRef (list);
            var factory_ref = new WeakObjectRef (factory);
            // The list keeps the factory alive while it is set; this ref keeps it across commits.
            list.set_data<Gtk.ListItemFactory> ("nogit-section-header-factory", factory);
            files.notify["is-working-tree"].connect ((o, p) => {
                apply_section_headers (
                    list_ref.get_obj () as Gtk.ListView,
                    factory_ref.get_obj () as Gtk.ListItemFactory,
                    o as FilesPanelViewModel
                );
            });
            apply_section_headers (list, factory, files);
        }

        private static void apply_section_headers (Gtk.ListView? list, Gtk.ListItemFactory? factory,
                                                   FilesPanelViewModel? files) {
            if (list == null || files == null) {
                return;
            }
            Gtk.ListItemFactory? want = files.is_working_tree ? factory : null;
            if (list.get_header_factory () != want) {
                list.set_header_factory (want);
            }
        }

        /**
         * Gives a commit's Files list (Log window, History, scoped log) the Working Tree's file
         * menu. Working-tree files are handled by a Working Tree view model of the list's own,
         * kept on the list's selection, with the Working Tree's actions in the list's `files`
         * action group; a commit's files get the same menu with the working-tree items greyed.
         */
        public static void attach_files_menu (
            Gtk.ListView? list,
            FilesPanelViewModel files,
            Gtk.Window window,
            NoGit.Services.RepositorySession session,
            NoGit.Services.AppServices? services,
            NoGit.Services.SettingsService? settings,
            Gtk.ListView? staged_list = null
        ) {
            if (list == null) {
                return;
            }
            var wt = new WorkingTreeViewModel (session);
            var group = new GLib.SimpleActionGroup ();
            var act_ctx = new ActionContext () {
                window = window,
                session = session,
                services = services,
                settings = settings,
                working_tree = wt
            };
            WorkingTreeActions.install (act_ctx, group);
            var win_ref = new WeakWindowRef (window);
            var f_ref = new WeakObjectRef (files);
            var s_ref = new WeakObjectRef (session);
            add_commit_file_action (group, "open_commit_file", win_ref, f_ref, s_ref, (w, abs) => {
                WorkingTreeActions.launch_path.begin (w, abs, false);
            });
            add_commit_file_action (group, "reveal_commit_file", win_ref, f_ref, s_ref, (w, abs) => {
                WorkingTreeActions.launch_path.begin (w, abs, true);
            });
            add_commit_file_action (group, "edit_commit_file", win_ref, f_ref, s_ref, (w, abs) => {
                WorkingTreeActions.edit_path.begin (w, abs);
            });
            add_commit_copy_action (group, "copy_commit_name", win_ref, f_ref, s_ref, SelectedTextKind.NAME);
            add_commit_copy_action (group, "copy_commit_path", win_ref, f_ref, s_ref, SelectedTextKind.RELATIVE_PATH);
            add_commit_copy_action (group, "copy_commit_absolute_path", win_ref, f_ref, s_ref,
                                    SelectedTextKind.ABSOLUTE_PATH);
            list.insert_action_group ("files", group);
            // The list owns its Working Tree view model; it goes with the list.
            list.set_data<WorkingTreeViewModel> ("nogit-files-wt", wt);
            list.set_data<GLib.SimpleActionGroup> ("nogit-files-actions", group);
            list.destroy.connect (() => { wt.dispose_vm (); });
            attach_files_menu_hook (list, f_ref, new WeakObjectRef (wt), new WeakObjectRef (group), s_ref);
            if (staged_list != null) {
                // The same actions; the first list keeps them alive.
                staged_list.insert_action_group ("files", group);
                attach_files_menu_hook (staged_list, f_ref, new WeakObjectRef (wt), new WeakObjectRef (group), s_ref);
            }
        }

        private static void attach_files_menu_hook (Gtk.ListView list, WeakObjectRef f_ref, WeakObjectRef wt_ref,
                                                    WeakObjectRef g_ref, WeakObjectRef s_ref) {
            var menu = new GLib.Menu ();
            var list_ref = new WeakObjectRef (list);
            var menu_ref = new WeakObjectRef (menu);
            // The menu is rebuilt for each right-click; the list keeps it alive.
            list.set_data<GLib.Menu> ("nogit-commit-files-menu", menu);
            ContextMenu.attach_with_hook (list, menu, (x, y) => {
                var lv = list_ref.get_obj () as Gtk.ListView;
                var m = menu_ref.get_obj () as GLib.Menu;
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var w = wt_ref.get_obj () as WorkingTreeViewModel;
                var g = g_ref.get_obj () as GLib.SimpleActionGroup;
                var sess = s_ref.get_obj () as NoGit.Services.RepositorySession;
                if (lv == null || m == null) {
                    return;
                }
                m.remove_all ();
                uint pos = ContextMenu.listview_position_at (lv, x, y);
                if (f == null || w == null || g == null || sess == null || pos == Gtk.INVALID_LIST_POSITION) {
                    return;
                }
                // A right-click outside the selection selects that file alone, like a desktop list.
                var sel = lv.get_model ();
                if (sel != null && !sel.is_selected (pos)) {
                    sel.select_item (pos, true);
                }
                populate_files_menu (m, f, w, g, sess.info.work_tree != null);
            });
        }

        /**
         * Fills `m` with the file menu for the selection of `f`: for working-tree files, the
         * Working Tree's menu over `wt` (put on the same files), run through `group`.
         */
        public static void populate_files_menu (GLib.Menu m, FilesPanelViewModel f, WorkingTreeViewModel wt,
                                                  GLib.ActionGroup group, bool has_tree) {
            var rows = f.selected_rows ();
            if (f.is_working_tree && rows.size > 0) {
                var working = new Gee.ArrayList<WorkingFileRow> ();
                foreach (var r in rows) {
                    if (r.working_row != null) {
                        working.add (r.working_row);
                    }
                }
                wt.select_rows (working, f.selected != null ? f.selected.working_row : null);
                StatusLists.fill_file_menu (m, FilesMenuModel.build (wt), "files.files_menu_disabled", group);
            } else {
                StatusLists.fill_file_menu (m, FilesMenuModel.build_for_commit (f, has_tree),
                                            "files.files_menu_disabled", group);
            }
        }

        private delegate void PathFunc (Gtk.Window win, string abs);

        private class PathFuncBox : GLib.Object {
            public PathFunc func;

            public PathFuncBox (owned PathFunc f) {
                func = (owned) f;
            }
        }

        /* An action on the focused file's path in the working tree. */
        private static void add_commit_file_action (GLib.SimpleActionGroup group, string name, WeakWindowRef win_ref,
                                                    WeakObjectRef f_ref, WeakObjectRef s_ref, owned PathFunc func) {
            var box = new PathFuncBox ((owned) func);
            var act = new GLib.SimpleAction (name, null);
            act.activate.connect (() => {
                var w = win_ref.get_window ();
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var sess = s_ref.get_obj () as NoGit.Services.RepositorySession;
                var rows = f != null ? f.selected_rows () : null;
                if (w == null || sess == null || rows == null || rows.size != 1 || sess.info.work_tree == null) {
                    return;
                }
                string? abs = sess.info.work_tree.resolve_relative_path (rows.get (0).path).get_path ();
                if (abs != null) {
                    box.func (w, abs);
                }
            });
            group.add_action (act);
        }

        private static void add_commit_copy_action (GLib.SimpleActionGroup group, string name, WeakWindowRef win_ref,
                                                    WeakObjectRef f_ref, WeakObjectRef s_ref, SelectedTextKind kind) {
            var act = new GLib.SimpleAction (name, null);
            act.activate.connect (() => {
                var w = win_ref.get_window ();
                var f = f_ref.get_obj () as FilesPanelViewModel;
                var sess = s_ref.get_obj () as NoGit.Services.RepositorySession;
                if (w == null || f == null) {
                    return;
                }
                GLib.File? root = sess != null ? sess.info.work_tree : null;
                string text = f.selected_text (kind, root);
                if (text != "") {
                    w.get_clipboard ().set_text (text);
                }
            });
            group.add_action (act);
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

    /**
     * Pass-through of a Files list's {@link FileRowStore} that adds sections: the working-tree
     * rows and the staged rows (see {@link FileRowStore.section_split}). A commit's files are
     * one section. Positions and items are the store's own.
     */
    internal class FileSectionModel : GLib.Object, GLib.ListModel, Gtk.SectionModel {
        private FileRowStore store;

        public FileSectionModel (FileRowStore store) {
            this.store = store;
            store.items_changed.connect (on_store_items_changed);
        }

        ~FileSectionModel () {
            store.items_changed.disconnect (on_store_items_changed);
        }

        private void on_store_items_changed (uint position, uint removed, uint added) {
            items_changed (position, removed, added);
        }

        public GLib.Type get_item_type () {
            return typeof (FileRow);
        }

        public uint get_n_items () {
            return store.get_n_items ();
        }

        public GLib.Object? get_item (uint position) {
            return store.get_item (position);
        }

        public void get_section (uint position, out uint out_start, out uint out_end) {
            uint n = store.get_n_items ();
            if (position >= n) {
                out_start = n;
                out_end = uint.MAX;
                return;
            }
            uint split = store.section_split ();
            if (position < split) {
                out_start = 0;
                out_end = split;
            } else {
                out_start = split;
                out_end = n;
            }
        }
    }

    /**
     * The two slices of a split Files panel over one {@link FileRowStore}: the working-tree rows
     * `[0, split)` and the staged rows `[split, n)` (see {@link FileRowStore.section_split}).
     * A commit's files are all in `unstaged`.
     */
    internal class FileSplitSlices : GLib.Object {
        private FileRowStore store;
        public Gtk.SliceListModel unstaged { get; private set; }
        public Gtk.SliceListModel staged { get; private set; }

        /** The slices were brought up to date with the store. */
        public signal void changed ();

        public FileSplitSlices (FileRowStore store) {
            this.store = store;
            uint split = store.section_split ();
            unstaged = new Gtk.SliceListModel (store, 0, split);
            staged = new Gtk.SliceListModel (store, split, store.get_n_items () - split);
            // After the slices' own handlers: they follow the rows, this moves the boundary.
            store.items_changed.connect (on_store_items_changed);
        }

        ~FileSplitSlices () {
            store.items_changed.disconnect (on_store_items_changed);
        }

        private void on_store_items_changed (uint position, uint removed, uint added) {
            uint split = store.section_split ();
            uint rest = store.get_n_items () - split;
            if (unstaged.get_size () != split) {
                unstaged.set_size (split);
            }
            if (staged.get_offset () != split) {
                staged.set_offset (split);
            }
            if (staged.get_size () != rest) {
                staged.set_size (rest);
            }
            changed ();
        }

        /** The selection showing `row` (`a` over `unstaged`, `b` over `staged`) and its position there. */
        public bool locate (FileRow row, out uint pos, out Gtk.MultiSelection? target,
                            Gtk.MultiSelection a, Gtk.MultiSelection b) {
            uint p = row.position;
            if (p < unstaged.get_n_items () && unstaged.get_item (p) == row) {
                pos = p;
                target = a;
                return true;
            }
            uint off = staged.get_offset ();
            if (p >= off && p - off < staged.get_n_items () && staged.get_item (p - off) == row) {
                pos = p - off;
                target = b;
                return true;
            }
            pos = 0;
            target = null;
            return false;
        }
    }

    /**
     * Keeps a split Files panel's divider at a share of the height: half to start with, then
     * wherever the divider is dragged to, kept as the panel grows or shrinks. Only while both
     * lists show: with one alone it has the whole height.
     */
    internal class PanedRatio : GLib.Object {
        private const string KEY = "nogit-paned-ratio";
        private double ratio = 0.5;
        private int last_max = -1;
        private bool applying = false;

        public static void attach (Gtk.Paned paned) {
            var r = new PanedRatio ();
            paned.set_data<PanedRatio> (KEY, r);
            paned.notify["max-position"].connect (on_max_position);
            paned.notify["position"].connect (on_position);
            apply (paned);
        }

        /* A new height: put the divider back at its share. */
        private static void on_max_position (GLib.Object obj, GLib.ParamSpec pspec) {
            apply (obj as Gtk.Paned);
        }

        /* The divider moved at the same height (dragged, or moved with the keyboard): that is
           the new share. Moves that come with a new height are the paned's own resizing. */
        private static void on_position (GLib.Object obj, GLib.ParamSpec pspec) {
            var paned = obj as Gtk.Paned;
            var r = paned != null ? paned.get_data<PanedRatio> (KEY) : null;
            if (r == null || r.applying || !both_shown (paned) || paned.max_position <= 0
                || paned.max_position != r.last_max) {
                return;
            }
            r.ratio = ((double) paned.position / paned.max_position).clamp (0.05, 0.95);
        }

        public static void apply (Gtk.Paned? paned) {
            var r = paned != null ? paned.get_data<PanedRatio> (KEY) : null;
            if (r == null || !both_shown (paned) || paned.max_position <= 0) {
                return;
            }
            r.last_max = paned.max_position;
            int want = (int) GLib.Math.round (r.ratio * paned.max_position);
            if (paned.position != want) {
                r.applying = true;
                paned.set_position (want);
                r.applying = false;
            }
        }

        private static bool both_shown (Gtk.Paned paned) {
            var a = paned.get_start_child ();
            var b = paned.get_end_child ();
            return a != null && b != null && a.get_visible () && b.get_visible ();
        }
    }
}
