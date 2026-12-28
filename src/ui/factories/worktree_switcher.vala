using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * The worktree switcher (D4): a popover with a filter, the worktrees (rows as in the
     * Worktrees panel; the selected one shows Switch ⏎ and a new-window button, a missing one
     * Prune) and a footer (New Worktree…, Prune stale (n)). Enter switches this window,
     * Ctrl+Enter opens a new one. It opens from the Standard window's worktree button and
     * from the status-bar chip, and with Ctrl+Alt+W (`repo.worktree_switcher`).
     */
    public class WorktreeSwitcher : GLib.Object {

        /** Standard chrome: the worktree half of the repository button. */
        public static void attach_button (Gtk.Builder builder, Gtk.Window window, WorktreeSwitcherViewModel vm) {
            var btn = builder.get_object ("standard_worktree_switcher_btn") as Gtk.MenuButton;
            var label = builder.get_object ("standard_worktree_switcher_label") as Gtk.Label;
            var dot = builder.get_object ("standard_worktree_switcher_dot") as Gtk.Widget;
            if (btn == null) {
                return;
            }
            if (label != null) {
                vm.bind_property ("label", label, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (dot != null) {
                bind_color_class (vm, dot, "sg-wt-");
            }
            var btn_ref = new WeakObjectRef (btn);
            var vm_ref = new WeakObjectRef (vm);
            vm.notify["label"].connect (() => sync_button_a11y (vm_ref, btn_ref));
            sync_button_a11y (vm_ref, btn_ref);
            btn.set_popover (build (window, vm));
        }

        private static void sync_button_a11y (WeakObjectRef vm_ref, WeakObjectRef btn_ref) {
            var v = vm_ref.get_obj () as WorktreeSwitcherViewModel;
            var b = btn_ref.get_obj () as Gtk.Widget;
            if (v != null && b != null) {
                /* TRANSLATORS: accessible name of the worktree button; %s is e.g. "login in smartgit-login". */
                AccessibilityHelper.set_accessible_label (b, _("Worktree: %s").printf (v.label));
            }
        }

        /**
         * The status-bar chip "Worktree: <folder>" in the worktree's color. It shows while the
         * repository has more than one worktree, and while its switcher is open.
         */
        public static void attach_chip (Gtk.Builder builder, string chip_id, Gtk.Window window,
                                        WorktreeSwitcherViewModel vm) {
            var chip = builder.get_object (chip_id) as Gtk.MenuButton;
            var label = builder.get_object (chip_id + "_label") as Gtk.Label;
            if (chip == null || label == null) {
                return;
            }
            var pop = build (window, vm);
            chip.set_popover (pop);
            bind_color_class (vm, chip, "sg-wt-chip-");
            var vm_ref = new WeakObjectRef (vm);
            var chip_ref = new WeakObjectRef (chip);
            var label_ref = new WeakObjectRef (label);
            vm.notify["label"].connect (() => sync_chip (vm_ref, chip_ref, label_ref));
            vm.notify["total-count"].connect (() => sync_chip (vm_ref, chip_ref, label_ref));
            pop.closed.connect (() => sync_chip (vm_ref, chip_ref, label_ref));
            sync_chip (vm_ref, chip_ref, label_ref);
        }

        private static void sync_chip (WeakObjectRef vm_ref, WeakObjectRef chip_ref, WeakObjectRef label_ref) {
            var v = vm_ref.get_obj () as WorktreeSwitcherViewModel;
            var c = chip_ref.get_obj () as Gtk.MenuButton;
            var l = label_ref.get_obj () as Gtk.Label;
            if (v == null || c == null || l == null) {
                return;
            }
            var cur = v.session.worktrees.current;
            string folder = cur != null ? cur.display_name : v.repository_name;
            /* TRANSLATORS: status-bar chip; %s is the folder of the worktree this window shows. */
            l.label = _("Worktree: %s").printf (folder);
            c.tooltip_text = _("%s — switch worktree (Ctrl+Alt+W)").printf (v.label);
            AccessibilityHelper.set_accessible_label (c, l.label);
            bool open = c.popover != null && c.popover.visible;
            c.visible = v.total_count > 1 || open;
        }

        /* Keeps one "<prefix><color>" class on `w` for the current worktree's color. */
        private static void bind_color_class (WorktreeSwitcherViewModel vm, Gtk.Widget w, string prefix) {
            var w_ref = new WeakObjectRef (w);
            var vm_ref = new WeakObjectRef (vm);
            vm.notify["color"].connect (() => sync_color_class (vm_ref, w_ref, prefix));
            sync_color_class (vm_ref, w_ref, prefix);
        }

        private static void sync_color_class (WeakObjectRef vm_ref, WeakObjectRef w_ref, string prefix) {
            var v = vm_ref.get_obj () as WorktreeSwitcherViewModel;
            var w = w_ref.get_obj () as Gtk.Widget;
            if (v == null || w == null) {
                return;
            }
            foreach (unowned string c in WorktreeColors.PALETTE) {
                w.remove_css_class (prefix + c);
            }
            w.add_css_class (prefix + (v.color != "" ? v.color : WorktreeColors.MAIN_COLOR));
        }

        /**
         * `repo.worktree_switcher`: opens the switcher from the first of `buttons` that is
         * visible, else shows and opens the status chip `chip_id`.
         */
        public static void install_action (GLib.SimpleActionGroup group, Gtk.Builder builder,
                                           string[] buttons, string chip_id) {
            var b_ref = new WeakObjectRef (builder);
            string[] ids = buttons;
            string chip = chip_id;
            ActionRegistry.add (group, "worktree_switcher", null, (param) => {
                var b = b_ref.get_obj () as Gtk.Builder;
                if (b == null) {
                    return;
                }
                foreach (unowned string id in ids) {
                    var mb = b.get_object (id) as Gtk.MenuButton;
                    if (mb != null && mb.is_drawable ()) {
                        mb.popup ();
                        return;
                    }
                }
                var c = b.get_object (chip) as Gtk.MenuButton;
                if (c != null) {
                    c.visible = true;
                    c.popup ();
                }
            });
        }

        /** The popover for `window`, bound to `vm`. */
        public static Gtk.Popover build (Gtk.Window window, WorktreeSwitcherViewModel vm) {
            var pop = new Gtk.Popover ();
            pop.add_css_class ("sg-wt-switcher");
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            box.margin_top = 8;
            box.margin_bottom = 8;
            box.margin_start = 8;
            box.margin_end = 8;
            box.set_size_request (440, -1);

            var filter = new Gtk.SearchEntry ();
            filter.placeholder_text = _("Filter worktrees…");
            AccessibilityHelper.set_accessible_label (filter, _("Filter worktrees"));
            box.append (filter);

            var list = new Gtk.ListBox ();
            list.selection_mode = Gtk.SelectionMode.SINGLE;
            list.add_css_class ("sg-wt-switcher-list");
            AccessibilityHelper.set_accessible_label (list, _("Worktrees"));
            var scroll = new Gtk.ScrolledWindow ();
            scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scroll.propagate_natural_height = true;
            scroll.max_content_height = 360;
            scroll.child = list;
            box.append (scroll);

            box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
            var footer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var new_btn = new Gtk.Button.with_label (_("New Worktree…"));
            new_btn.add_css_class ("flat");
            new_btn.action_name = "repo.new_worktree";
            var prune_btn = new Gtk.Button ();
            prune_btn.add_css_class ("flat");
            prune_btn.action_name = "repo.prune_worktrees";
            var hint = new Gtk.Label (_("⏎ Switch · Ctrl+⏎ New window"));
            hint.hexpand = true;
            hint.xalign = 1;
            hint.add_css_class ("sg-muted");
            footer.append (new_btn);
            footer.append (prune_btn);
            footer.append (hint);
            box.append (footer);
            pop.child = box;

            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            var pop_ref = new WeakObjectRef (pop);
            var list_ref = new WeakObjectRef (list);
            var filter_ref = new WeakObjectRef (filter);
            var prune_ref = new WeakObjectRef (prune_btn);

            list.bind_model (vm.rows, (item) => make_row ((WorktreeRow) item, pop_ref, win_ref));
            list.row_selected.connect ((l, r) => show_row_actions (l));
            vm.rows.items_changed.connect (() => select_first (list_ref));
            vm.notify["stale-count"].connect (() => sync_prune (vm_ref, prune_ref));
            sync_prune (vm_ref, prune_ref);

            filter.search_changed.connect ((e) => {
                var v = vm_ref.get_obj () as WorktreeSwitcherViewModel;
                if (v != null) {
                    v.filter = e.text;
                }
            });
            pop.show.connect (() => {
                var f = filter_ref.get_obj () as Gtk.SearchEntry;
                if (f != null) {
                    f.text = "";
                    f.grab_focus ();
                }
                select_first (list_ref);
            });

            // Ctrl held on the click or Enter that activates a row opens a new window.
            bool ctrl_pending = false;
            var click = new Gtk.GestureClick ();
            click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            click.pressed.connect ((n, x, y) => {
                ctrl_pending = (click.get_current_event_state () & Gdk.ModifierType.CONTROL_MASK) != 0;
            });
            list.add_controller (click);
            list.row_activated.connect ((l, r) => {
                bool nw = ctrl_pending;
                ctrl_pending = false;
                var row = r.get_data<WorktreeRow> ("nogit-wt-row");
                if (row != null) {
                    activate (pop_ref, win_ref, row, nw);
                }
            });

            // Keys in the filter: arrows move the selection, Enter / Ctrl+Enter switch.
            var keys = new Gtk.EventControllerKey ();
            keys.key_pressed.connect ((kv, kc, state) => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                if (l == null) {
                    return false;
                }
                if (kv == Gdk.Key.Down || kv == Gdk.Key.Up) {
                    move_selection (l, kv == Gdk.Key.Down ? 1 : -1);
                    return true;
                }
                if (kv == Gdk.Key.Return || kv == Gdk.Key.KP_Enter) {
                    var r = l.get_selected_row ();
                    var row = r != null ? r.get_data<WorktreeRow> ("nogit-wt-row") : null;
                    if (row != null) {
                        activate (pop_ref, win_ref, row, (state & Gdk.ModifierType.CONTROL_MASK) != 0);
                    }
                    return true;
                }
                return false;
            });
            filter.add_controller (keys);
            return pop;
        }

        private static void sync_prune (WeakObjectRef vm_ref, WeakObjectRef prune_ref) {
            var v = vm_ref.get_obj () as WorktreeSwitcherViewModel;
            var b = prune_ref.get_obj () as Gtk.Button;
            if (v != null && b != null) {
                b.visible = v.stale_count > 0;
                /* TRANSLATORS: worktree switcher footer; %d worktrees whose folder is gone. */
                b.label = _("Prune stale (%d)").printf (v.stale_count);
            }
        }

        private static Gtk.Widget make_row (WorktreeRow row, WeakObjectRef pop_ref, WeakWindowRef win_ref) {
            var lr = new Gtk.ListBoxRow ();
            lr.set_data<WorktreeRow> ("nogit-wt-row", row);
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var w = new WorktreeRowWidget ();
            w.hexpand = true;
            w.bind (row);
            box.append (w);

            var actions = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            actions.valign = Gtk.Align.CENTER;
            actions.visible = false;
            if (row.is_missing) {
                var prune = new Gtk.Button.with_label (_("Prune"));
                prune.action_name = "repo.prune_worktrees";
                prune.tooltip_text = _("Forget worktrees whose folder no longer exists");
                prune.clicked.connect (() => popdown (pop_ref));
                actions.append (prune);
            } else if (row.can_switch) {
                var sw = new Gtk.Button.with_label (_("Switch ⏎"));
                sw.add_css_class ("sg-primary-btn");
                sw.tooltip_text = _("Show this worktree in this window");
                var nw = new Gtk.Button.from_icon_name ("window-new-symbolic");
                nw.tooltip_text = _("Open in New Window (Ctrl+⏎)");
                AccessibilityHelper.set_accessible_label (nw, _("Open in New Window"));
                sw.clicked.connect (() => activate (pop_ref, win_ref, row, false));
                nw.clicked.connect (() => activate (pop_ref, win_ref, row, true));
                actions.append (sw);
                actions.append (nw);
            }
            box.append (actions);
            lr.set_data<Gtk.Widget> ("nogit-wt-actions", actions);
            lr.child = box;
            AccessibilityHelper.set_accessible_label (lr, WorktreeRowWidget.accessible_text (row));
            return lr;
        }

        /* Only the selected row shows its buttons. */
        private static void show_row_actions (Gtk.ListBox list) {
            var sel = list.get_selected_row ();
            for (var c = list.get_first_child (); c != null; c = c.get_next_sibling ()) {
                var r = c as Gtk.ListBoxRow;
                var a = r != null ? r.get_data<Gtk.Widget> ("nogit-wt-actions") : null;
                if (a != null) {
                    a.visible = r == sel && a.get_first_child () != null;
                }
            }
        }

        /* Selects the first worktree this window can switch to (else the first row). */
        private static void select_first (WeakObjectRef list_ref) {
            var l = list_ref.get_obj () as Gtk.ListBox;
            if (l == null) {
                return;
            }
            Gtk.ListBoxRow? first = null;
            Gtk.ListBoxRow? first_switchable = null;
            for (int i = 0; ; i++) {
                var r = l.get_row_at_index (i);
                if (r == null) {
                    break;
                }
                first = first ?? r;
                var row = r.get_data<WorktreeRow> ("nogit-wt-row");
                if (first_switchable == null && row != null && row.can_switch) {
                    first_switchable = r;
                }
            }
            l.select_row (first_switchable ?? first);
            show_row_actions (l);
        }

        private static void move_selection (Gtk.ListBox l, int delta) {
            var sel = l.get_selected_row ();
            int idx = sel != null ? sel.get_index () + delta : 0;
            var next = l.get_row_at_index (idx);
            if (next != null) {
                l.select_row (next);
            }
        }

        private static void popdown (WeakObjectRef pop_ref) {
            var p = pop_ref.get_obj () as Gtk.Popover;
            if (p != null) {
                p.popdown ();
            }
        }

        /* Switches this window (or opens a new one) to `row`; the current and missing ones stay. */
        public static void activate (WeakObjectRef pop_ref, WeakWindowRef win_ref, WorktreeRow row, bool new_window) {
            if (!row.can_switch) {
                return;
            }
            popdown (pop_ref);
            var w = win_ref.get_window ();
            if (w != null) {
                ((Gtk.Widget) w).activate_action_variant (new_window ? "repo.worktree_new_window" : "repo.worktree_switch",
                                                          new GLib.Variant.string (row.path));
            }
        }
    }
}
