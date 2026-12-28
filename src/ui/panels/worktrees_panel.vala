using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Binds the Worktrees panel (D5): New Worktree…, Prune (n), a filter, and the worktree
     * rows. Double-click or Return shows a worktree in this window; with Ctrl, in a new
     * window. The right-click menu offers the row's actions (`repo.worktree_*`).
     */
    public class WorktreesPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            var vm = ctx.worktrees_vm;
            if (vm == null) {
                return;
            }
            var p = ctx.prefix;
            var list = ctx.builder.get_object ("%s_worktrees_list".printf (p)) as Gtk.ListView;
            var filter = ctx.builder.get_object ("%s_worktrees_filter".printf (p)) as Gtk.SearchEntry;
            var prune = ctx.builder.get_object ("%s_worktrees_prune".printf (p)) as Gtk.Button;
            var prune_bar = ctx.builder.get_object ("%s_worktrees_prune_bar".printf (p)) as Gtk.Revealer;
            var prune_label = ctx.builder.get_object ("%s_worktrees_prune_label".printf (p)) as Gtk.Label;
            var stack = ctx.builder.get_object ("%s_worktrees_stack".printf (p)) as Gtk.Stack;
            if (list == null) {
                return;
            }
            bind_list (list, vm);
            attach_branch_drop (stack != null ? (Gtk.Widget) stack : list);
            bind_toolbar (vm, filter, stack);
            if (prune != null && prune_bar != null && prune_label != null) {
                bind_prune_bar (vm, prune, prune_bar, prune_label);
            }
        }

        public static void bind_list (Gtk.ListView list, WorktreesPanelViewModel vm) {
            var selection = new Gtk.SingleSelection (vm.rows);
            selection.autoselect = false;
            selection.can_unselect = true;
            list.model = selection;
            list.factory = WorktreeRowWidget.factory ();
            list.set_data<Gtk.SingleSelection> ("nogit-worktree-selection", selection);

            var vm_ref = new WeakObjectRef (vm);
            var sel_ref = new WeakObjectRef (selection);
            selection.notify["selected"].connect (() => {
                var v = vm_ref.get_obj () as WorktreesPanelViewModel;
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                if (v != null && s != null) {
                    var r = s.selected_item as WorktreeRow;
                    if (v.selected != r) {
                        v.selected = r;
                    }
                }
            });
            vm.notify["selected"].connect (() => {
                var v = vm_ref.get_obj () as WorktreesPanelViewModel;
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                if (v == null || s == null) {
                    return;
                }
                uint want = Gtk.INVALID_LIST_POSITION;
                for (uint i = 0; v.selected != null && i < v.rows.get_n_items (); i++) {
                    if (v.rows.get_item (i) == v.selected) {
                        want = i;
                        break;
                    }
                }
                if (s.selected != want) {
                    s.selected = want;
                }
            });

            // Ctrl held on the click or Return that activates a row opens a new window.
            bool ctrl_pending = false;
            var click = new Gtk.GestureClick ();
            click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            click.pressed.connect ((n, x, y) => {
                ctrl_pending = (click.get_current_event_state () & Gdk.ModifierType.CONTROL_MASK) != 0;
            });
            list.add_controller (click);
            var keys = new Gtk.EventControllerKey ();
            keys.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            keys.key_pressed.connect ((kv, kc, state) => {
                if (kv == Gdk.Key.Return || kv == Gdk.Key.KP_Enter) {
                    ctrl_pending = (state & Gdk.ModifierType.CONTROL_MASK) != 0;
                }
                return false;
            });
            list.add_controller (keys);

            list.activate.connect ((l, pos) => {
                bool new_window = ctrl_pending;
                ctrl_pending = false;
                var v = vm_ref.get_obj () as WorktreesPanelViewModel;
                if (v == null || pos >= v.rows.get_n_items ()) {
                    return;
                }
                activate_row (l, (WorktreeRow) v.rows.get_item (pos), new_window);
            });

            var menu = new GLib.Menu ();
            list.set_data<GLib.Menu> ("nogit-worktree-menu", menu);
            var menu_ref = new WeakObjectRef (menu);
            ContextMenu.attach_to_listview (list, menu, (pos) => {
                var v = vm_ref.get_obj () as WorktreesPanelViewModel;
                var m = menu_ref.get_obj () as GLib.Menu;
                if (v == null || m == null || pos >= v.rows.get_n_items ()) {
                    return;
                }
                populate_menu (m, (WorktreeRow) v.rows.get_item (pos));
            });
        }

        /**
         * A branch row dropped on the panel opens New Worktree for that branch
         * (`repo.new_worktree_for_branch`, as its menu's "Check Out in New Worktree…").
         */
        public static void attach_branch_drop (Gtk.Widget target) {
            var drop = new Gtk.DropTarget (typeof (string), Gdk.DragAction.COPY);
            drop.preload = true;   // so hovering can tell a branch from other text
            var target_ref = new WeakObjectRef (target);
            drop.enter.connect ((t, x, y) => branch_drop_hover (t, target_ref));
            drop.motion.connect ((t, x, y) => branch_drop_hover (t, target_ref));
            drop.leave.connect ((t) => {
                var w = target_ref.get_obj () as Gtk.Widget;
                if (w != null) {
                    w.remove_css_class ("sg-wt-drop-target");
                }
            });
            drop.drop.connect ((t, val, x, y) => {
                var w = target_ref.get_obj () as Gtk.Widget;
                if (w == null) {
                    return false;
                }
                w.remove_css_class ("sg-wt-drop-target");
                return drop_branch (w, val);
            });
            target.add_controller (drop);
        }

        private static Gdk.DragAction branch_drop_hover (Gtk.DropTarget t, WeakObjectRef target_ref) {
            var w = target_ref.get_obj () as Gtk.Widget;
            bool ok = PanelRows.branch_from_drop (t.get_value ()) != null;
            if (w != null) {
                if (ok) {
                    w.add_css_class ("sg-wt-drop-target");
                } else {
                    w.remove_css_class ("sg-wt-drop-target");
                }
            }
            return ok ? Gdk.DragAction.COPY : 0;
        }

        /** Opens New Worktree for the branch `val` carries; false when it carries none. */
        public static bool drop_branch (Gtk.Widget target, GLib.Value val) {
            string? branch = PanelRows.branch_from_drop (val);
            if (branch == null) {
                return false;
            }
            return target.activate_action_variant ("repo.new_worktree_for_branch", new GLib.Variant.string (branch));
        }

        /** Switches this window (or, with `new_window`, opens a window) to `row`; the current one stays. */
        public static void activate_row (Gtk.Widget from, WorktreeRow row, bool new_window) {
            if (!row.can_switch) {
                return;
            }
            from.activate_action_variant (new_window ? "repo.worktree_new_window" : "repo.worktree_switch",
                                          new GLib.Variant.string (row.path));
        }

        private static void bind_toolbar (WorktreesPanelViewModel vm, Gtk.SearchEntry? filter, Gtk.Stack? stack) {
            var vm_ref = new WeakObjectRef (vm);
            if (filter != null) {
                AccessibilityHelper.set_accessible_label (filter, _("Filter worktrees"));
                filter.search_changed.connect ((e) => {
                    var v = vm_ref.get_obj () as WorktreesPanelViewModel;
                    if (v != null) {
                        v.filter = e.text;
                    }
                });
            }
            if (stack != null) {
                var stack_ref = new WeakObjectRef (stack);
                vm.rows.items_changed.connect (() => sync_empty (vm_ref, stack_ref));
                sync_empty (vm_ref, stack_ref);
            }
        }

        /* The bar under the list appears only while some worktree's folder is gone. */
        private static void bind_prune_bar (WorktreesPanelViewModel vm, Gtk.Button prune, Gtk.Revealer bar, Gtk.Label label) {
            var vm_ref = new WeakObjectRef (vm);
            var bar_ref = new WeakObjectRef (bar);
            var label_ref = new WeakObjectRef (label);
            var prune_ref = new WeakObjectRef (prune);
            vm.notify["stale-count"].connect (() => sync_prune (vm_ref, bar_ref, label_ref, prune_ref));
            sync_prune (vm_ref, bar_ref, label_ref, prune_ref);
        }

        private static void sync_prune (WeakObjectRef vm_ref, WeakObjectRef bar_ref, WeakObjectRef label_ref,
                                        WeakObjectRef prune_ref) {
            var v = vm_ref.get_obj () as WorktreesPanelViewModel;
            var bar = bar_ref.get_obj () as Gtk.Revealer;
            var l = label_ref.get_obj () as Gtk.Label;
            var b = prune_ref.get_obj () as Gtk.Button;
            if (v == null || bar == null || l == null || b == null) {
                return;
            }
            int n = v.stale_count;
            bar.reveal_child = n > 0;
            l.label = ngettext ("%d folder is gone.", "%d folders are gone.", n).printf (n);
            l.tooltip_text = ngettext ("%d worktree's folder no longer exists.", "%d worktrees' folders no longer exist.", n).printf (n);
            /* TRANSLATORS: Worktrees panel button; %d is the number of worktrees whose folder is gone. */
            b.label = _("Prune (%d)").printf (n);
            AccessibilityHelper.set_accessible_label (b, ngettext ("Prune %d stale worktree", "Prune %d stale worktrees", n).printf (n));
        }

        private static void sync_empty (WeakObjectRef vm_ref, WeakObjectRef stack_ref) {
            var v = vm_ref.get_obj () as WorktreesPanelViewModel;
            var st = stack_ref.get_obj () as Gtk.Stack;
            if (v != null && st != null) {
                bool empty = v.rows.get_n_items () == 0 && v.filter.strip () != "";
                st.visible_child_name = empty ? "empty" : "list";
            }
        }

        /** The row's right-click menu; only the actions that apply to it are listed. */
        public static void populate_menu (GLib.Menu menu, WorktreeRow row) {
            menu.remove_all ();
            string path = row.path;
            if (row.is_missing) {
                // Its folder is gone: git can only forget it.
                var section = new GLib.Menu ();
                var prune = new GLib.MenuItem (_("Prune Stale Worktrees"), null);
                prune.set_detailed_action ("repo.prune_worktrees");
                section.append_item (prune);
                menu.append_section (null, section);
                return;
            }
            var open = new GLib.Menu ();
            if (row.can_switch) {
                open.append_item (item (_("Switch Here"), "repo.worktree_switch", path));
                open.append_item (item (_("Open in New Window"), "repo.worktree_new_window", path));
            }
            open.append_item (item (_("Reveal in File Manager"), "repo.reveal_worktree", path));
            if (open.get_n_items () > 0) {
                menu.append_section (null, open);
            }

            var edit = new GLib.Menu ();
            if (row.can_move) {
                edit.append_item (item (_("Rename / Move…"), "repo.worktree_move", path));
            }
            var colors = new GLib.Menu ();
            foreach (unowned string c in WorktreeColors.PALETTE) {
                string label = color_label (c);
                if (c == row.color) {
                    /* TRANSLATORS: the worktree's current color in the Change Color menu. */
                    label = _("%s (current)").printf (label);
                }
                colors.append_item (item (label, "repo.worktree_set_color", "%s|%s".printf (path, c)));
            }
            edit.append_submenu (_("Change Color"), colors);
            if (row.can_lock) {
                edit.append_item (item (_("Lock…"), "repo.worktree_lock", path));
            } else if (row.can_unlock) {
                edit.append_item (item (_("Unlock"), "repo.worktree_unlock", path));
            }
            if (edit.get_n_items () > 0) {
                menu.append_section (null, edit);
            }

            var remove = new GLib.Menu ();
            if (row.can_remove) {
                remove.append_item (item (_("Remove Worktree…"), "repo.remove_worktree", path));
            }
            if (remove.get_n_items () > 0) {
                menu.append_section (null, remove);
            }
        }

        /** The palette color's name as the menus show it. */
        public static string color_label (string name) {
            switch (name) {
                case "blue": return _("Blue");
                case "teal": return _("Teal");
                case "orange": return _("Orange");
                case "purple": return _("Purple");
                case "yellow": return _("Yellow");
                case "pink": return _("Pink");
                case "green": return _("Green");
                case "red": return _("Red");
                default: return name;
            }
        }

        private static GLib.MenuItem item (string label, string action, string target) {
            var mi = new GLib.MenuItem (label, null);
            mi.set_action_and_target_value (action, new GLib.Variant.string (target));
            return mi;
        }
    }
}
