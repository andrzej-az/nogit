using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * New Worktree dialog (`dialog_new_worktree` in `dialogs_new_worktree.ui`) bound to
     * {@link NewWorktreeViewModel}. The context's `worktree_branch` (a local or remote branch)
     * or `start_commit` presets it; after Create it acts on the "Then" choice.
     */
    public class NewWorktreeDialogView : View {
        public NewWorktreeViewModel? view_model { get; private set; }

        protected override void configure () {
            if (context != null && context.session != null) {
                var s = context.session;
                if (context.worktree_branch != null && context.worktree_branch != "") {
                    view_model = NewWorktreeViewModel.for_branch (s, context.worktree_branch);
                } else if (context.start_commit != null) {
                    view_model = NewWorktreeViewModel.for_commit (s, context.start_commit);
                } else {
                    view_model = new NewWorktreeViewModel (s);
                }
            }
            configure_new_worktree_dialog (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private delegate void SyncFn ();

        private const string[] MODE_IDS = { "nw_mode_new", "nw_mode_existing", "nw_mode_detached" };
        private const string[] STACK_PAGES = { "new", "existing", "detached" };
        private const string[] AFTER_IDS = { "nw_after_switch", "nw_after_window", "nw_after_stay" };

        /* Static on purpose: closures must not capture `this` (see View). */
        internal static void configure_new_worktree_dialog (Gtk.Builder builder, Gtk.Window window,
                                                            NewWorktreeViewModel? vm) {
            ViewHelpers.wire_close_button (builder, "nw_cancel_btn", window);
            if (vm == null) {
                ViewHelpers.wire_close_button (builder, "nw_create_btn", window);
                return;
            }
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);

            bind_mode (builder, vm, vm_ref);
            bind_entries (builder, vm);
            bind_existing (builder, vm, vm_ref);
            bind_messages (builder, vm, vm_ref);
            bind_folder (builder, window, vm, vm_ref, win_ref);
            bind_colors (builder, vm, vm_ref);
            bind_options (builder, vm);
            bind_after (builder, vm, vm_ref);

            var cmd_label = builder.get_object ("nw_command_label") as Gtk.Label;
            var cmd_box = builder.get_object ("nw_command_box") as Gtk.Widget;
            if (cmd_label != null && cmd_box != null) {
                vm.bind_property ("command-preview", cmd_label, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("command-preview", cmd_box, "visible", GLib.BindingFlags.SYNC_CREATE,
                    (b, from, ref to) => { to.set_boolean (from.get_string () != ""); return true; });
                AccessibilityHelper.set_accessible_label (cmd_label, _("Git command"));
            }
            var err = builder.get_object ("nw_error_label") as Gtk.Label;
            if (err != null) {
                vm.bind_property ("error-message", err, "label", GLib.BindingFlags.SYNC_CREATE,
                    (b, from, ref to) => { to.set_string (from.get_string () ?? ""); return true; });
                vm.bind_property ("error-message", err, "visible", GLib.BindingFlags.SYNC_CREATE,
                    (b, from, ref to) => {
                        string? m = from.get_string ();
                        to.set_boolean (m != null && m != "");
                        return true;
                    });
            }

            var create = builder.get_object ("nw_create_btn") as Gtk.Button;
            if (create != null) {
                vm.bind_property ("can-create", create, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                window.set_default_widget (create);
                create.clicked.connect (() => {
                    run_create.begin (vm_ref, win_ref);
                });
            }
            var first = builder.get_object (vm.mode == WorktreeAddMode.DETACHED ? "nw_commit_entry"
                                            : vm.mode == WorktreeAddMode.EXISTING_BRANCH ? "nw_existing_dropdown"
                                            : "nw_branch_entry") as Gtk.Widget;
            if (first != null) {
                window.set_focus (first);
            }
        }

        private static int mode_index (WorktreeAddMode m) {
            switch (m) {
                case WorktreeAddMode.EXISTING_BRANCH: return 1;
                case WorktreeAddMode.DETACHED: return 2;
                default: return 0;
            }
        }

        private static WorktreeAddMode mode_at (int i) {
            switch (i) {
                case 1: return WorktreeAddMode.EXISTING_BRANCH;
                case 2: return WorktreeAddMode.DETACHED;
                default: return WorktreeAddMode.NEW_BRANCH;
            }
        }

        private static void bind_mode (Gtk.Builder builder, NewWorktreeViewModel vm, WeakObjectRef vm_ref) {
            var stack = builder.get_object ("nw_mode_stack") as Gtk.Stack;
            var stack_ref = stack != null ? new WeakObjectRef (stack) : null;
            var toggles = new Gtk.ToggleButton?[3];
            for (int i = 0; i < 3; i++) {
                var t = builder.get_object (MODE_IDS[i]) as Gtk.ToggleButton;
                toggles[i] = t;
                if (t == null) {
                    continue;
                }
                int idx = i;
                t.toggled.connect ((tb) => {
                    var v = vm_ref.get_obj () as NewWorktreeViewModel;
                    if (v != null && tb.active && v.mode != mode_at (idx)) {
                        v.mode = mode_at (idx);
                    }
                });
            }
            var b_ref = new WeakObjectRef (builder);
            vm.notify["mode"].connect (() => sync_mode (vm_ref, b_ref, stack_ref));
            sync_mode (vm_ref, b_ref, stack_ref);
        }

        private static void sync_mode (WeakObjectRef vm_ref, WeakObjectRef b_ref, WeakObjectRef? stack_ref) {
            var v = vm_ref.get_obj () as NewWorktreeViewModel;
            var b = b_ref.get_obj () as Gtk.Builder;
            if (v == null || b == null) {
                return;
            }
            int i = mode_index (v.mode);
            var t = b.get_object (MODE_IDS[i]) as Gtk.ToggleButton;
            if (t != null && !t.active) {
                t.active = true;
            }
            var st = stack_ref != null ? stack_ref.get_obj () as Gtk.Stack : null;
            if (st != null) {
                st.visible_child_name = STACK_PAGES[i];
            }
        }

        private static void bind_entries (Gtk.Builder builder, NewWorktreeViewModel vm) {
            string[] ids = { "nw_branch_entry", "nw_start_entry", "nw_commit_entry", "nw_path_entry" };
            string[] props = { "branch-name", "start-point", "commitish", "path" };
            for (int i = 0; i < ids.length; i++) {
                var e = builder.get_object (ids[i]) as Gtk.Entry;
                if (e != null) {
                    vm.bind_property (props[i], e, "text", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                    e.activates_default = true;
                }
            }
        }

        private static void bind_existing (Gtk.Builder builder, NewWorktreeViewModel vm, WeakObjectRef vm_ref) {
            var dd = builder.get_object ("nw_existing_dropdown") as Gtk.DropDown;
            var note = builder.get_object ("nw_track_note") as Gtk.Label;
            if (dd == null) {
                return;
            }
            dd.expression = new Gtk.PropertyExpression (typeof (WorktreeBranchChoice), null, "name");
            dd.model = vm.branch_choices;
            dd.factory = choice_factory (true);
            dd.list_factory = choice_factory (false);
            var dd_ref = new WeakObjectRef (dd);
            var note_ref = note != null ? new WeakObjectRef (note) : null;
            bool syncing = false;
            dd.notify["selected"].connect (() => {
                var v = vm_ref.get_obj () as NewWorktreeViewModel;
                var d = dd_ref.get_obj () as Gtk.DropDown;
                if (v == null || d == null || syncing) {
                    return;
                }
                var ch = d.selected_item as WorktreeBranchChoice;
                if (ch != null && v.mode == WorktreeAddMode.EXISTING_BRANCH && v.existing_branch != ch.name) {
                    v.existing_branch = ch.name;
                }
            });
            SyncFn sync = () => {
                var v = vm_ref.get_obj () as NewWorktreeViewModel;
                var d = dd_ref.get_obj () as Gtk.DropDown;
                if (v == null || d == null) {
                    return;
                }
                syncing = true;
                uint want = Gtk.INVALID_LIST_POSITION;
                for (uint i = 0; i < v.branch_choices.get_n_items (); i++) {
                    if (((WorktreeBranchChoice) v.branch_choices.get_item (i)).name == v.existing_branch) {
                        want = i;
                        break;
                    }
                }
                if (d.selected != want) {
                    d.selected = want;
                }
                syncing = false;
                var n = note_ref != null ? note_ref.get_obj () as Gtk.Label : null;
                if (n != null) {
                    var ch = v.choice_for (v.existing_branch.strip ());
                    n.visible = v.track_remote && ch != null;
                    if (ch != null && v.track_remote) {
                        /* TRANSLATORS: New Worktree dialog; %1$s is the new local branch, %2$s the remote branch. */
                        n.label = _("Creates the local branch “%1$s” tracking %2$s.").printf (ch.local_name, ch.name);
                    }
                }
            };
            vm.notify["existing-branch"].connect (() => sync ());
            vm.notify["track-remote"].connect (() => sync ());
            vm.branch_choices.items_changed.connect (() => sync ());
            sync ();
        }

        /* Branch name, plus where it is open or "new tracking branch" for remotes (list only). */
        private static Gtk.SignalListItemFactory choice_factory (bool compact) {
            var f = new Gtk.SignalListItemFactory ();
            f.setup.connect ((obj) => {
                var li = (Gtk.ListItem) obj;
                var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var name = new Gtk.Label ("");
                name.xalign = 0;
                name.ellipsize = Pango.EllipsizeMode.MIDDLE;
                box.append (name);
                if (!compact) {
                    var extra = new Gtk.Label ("");
                    extra.xalign = 0;
                    extra.hexpand = true;
                    extra.add_css_class ("sg-secondary");
                    box.append (extra);
                }
                li.child = box;
            });
            f.bind.connect ((obj) => {
                var li = (Gtk.ListItem) obj;
                var ch = li.item as WorktreeBranchChoice;
                var box = li.child as Gtk.Box;
                if (ch == null || box == null) {
                    return;
                }
                var name = box.get_first_child () as Gtk.Label;
                name.label = ch.name;
                var extra = name.get_next_sibling () as Gtk.Label;
                if (extra != null) {
                    extra.label = !ch.selectable ? "— " + ch.reason
                        : ch.is_remote ? _("→ new local branch “%s”").printf (ch.local_name) : "";
                    box.sensitive = ch.selectable;
                }
            });
            return f;
        }

        private static void bind_messages (Gtk.Builder builder, NewWorktreeViewModel vm, WeakObjectRef vm_ref) {
            var choice = builder.get_object ("nw_choice_message") as Gtk.Label;
            var folder = builder.get_object ("nw_folder_message") as Gtk.Label;
            if (choice == null || folder == null) {
                return;
            }
            var c_ref = new WeakObjectRef (choice);
            var f_ref = new WeakObjectRef (folder);
            vm.notify["validation-message"].connect (() => sync_messages (vm_ref, c_ref, f_ref));
            vm.notify["validation-target"].connect (() => sync_messages (vm_ref, c_ref, f_ref));
            vm.notify["validation-is-prompt"].connect (() => sync_messages (vm_ref, c_ref, f_ref));
            sync_messages (vm_ref, c_ref, f_ref);
        }

        private static void sync_messages (WeakObjectRef vm_ref, WeakObjectRef c_ref, WeakObjectRef f_ref) {
            var v = vm_ref.get_obj () as NewWorktreeViewModel;
            var c = c_ref.get_obj () as Gtk.Label;
            var f = f_ref.get_obj () as Gtk.Label;
            if (v == null || c == null || f == null) {
                return;
            }
            foreach (var l in new Gtk.Label[] { c, f }) {
                bool mine = (l == c && v.validation_target == "choice") || (l == f && v.validation_target == "folder");
                l.visible = mine && v.validation_message != "";
                l.label = mine ? v.validation_message : "";
                // An empty field only gets a quiet prompt; a real problem is shown as an error.
                if (mine && v.validation_is_prompt) {
                    l.remove_css_class ("sg-nw-error");
                    l.add_css_class ("sg-secondary");
                } else {
                    l.remove_css_class ("sg-secondary");
                    l.add_css_class ("sg-nw-error");
                }
            }
        }

        private static void bind_folder (Gtk.Builder builder, Gtk.Window window, NewWorktreeViewModel vm,
                                         WeakObjectRef vm_ref, WeakWindowRef win_ref) {
            var hint = builder.get_object ("nw_folder_hint") as Gtk.Label;
            if (hint != null) {
                vm.bind_property ("path-edited", hint, "visible", GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.INVERT_BOOLEAN);
            }
            var reset = builder.get_object ("nw_path_reset_btn") as Gtk.Button;
            if (reset != null) {
                vm.bind_property ("path-edited", reset, "visible", GLib.BindingFlags.SYNC_CREATE);
                reset.clicked.connect (() => {
                    var v = vm_ref.get_obj () as NewWorktreeViewModel;
                    if (v != null) {
                        v.follow_suggested_path ();
                    }
                });
            }
            var browse = builder.get_object ("nw_browse_btn") as Gtk.Button;
            if (browse != null) {
                browse.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as NewWorktreeViewModel;
                    if (w != null && v != null) {
                        browse_folder.begin (w, v);
                    }
                });
            }
        }

        private static async void browse_folder (Gtk.Window win, NewWorktreeViewModel vm) {
            var dialog = new Gtk.FileDialog ();
            dialog.set_title (_("Choose the Worktree Folder"));
            string current = vm.path.strip ();
            if (current != "") {
                var parent = GLib.File.new_for_path (current).get_parent ();
                if (parent != null && parent.query_exists (null)) {
                    dialog.set_initial_folder (parent);
                }
            }
            try {
                var folder = yield dialog.select_folder (win, null);
                string? p = folder != null ? folder.get_path () : null;
                if (p != null && p != "") {
                    vm.use_browsed_folder (p);
                }
            } catch (GLib.Error e) {
                // dismissed
            }
        }

        private static void bind_colors (Gtk.Builder builder, NewWorktreeViewModel vm, WeakObjectRef vm_ref) {
            var box = builder.get_object ("nw_color_box") as Gtk.Box;
            if (box == null) {
                return;
            }
            Gtk.ToggleButton? group = null;
            foreach (unowned string c in WorktreeColors.PALETTE) {
                var t = new Gtk.ToggleButton ();
                t.add_css_class ("sg-wt-swatch");
                t.add_css_class ("sg-wt-" + c);
                string label = WorktreesPanel.color_label (c);
                t.tooltip_text = label;
                AccessibilityHelper.set_accessible_label (t, label);
                t.set_data<string> ("nogit-wt-color", c);
                if (group != null) {
                    t.group = group;
                } else {
                    group = t;
                }
                t.active = c == vm.color;
                string color = c;
                t.toggled.connect ((tb) => {
                    var v = vm_ref.get_obj () as NewWorktreeViewModel;
                    if (v != null && tb.active && v.color != color) {
                        v.color = color;
                    }
                });
                box.append (t);
            }
            var box_ref = new WeakObjectRef (box);
            vm.notify["color"].connect (() => {
                var v = vm_ref.get_obj () as NewWorktreeViewModel;
                var bx = box_ref.get_obj () as Gtk.Box;
                if (v == null || bx == null) {
                    return;
                }
                for (var ch = bx.get_first_child (); ch != null; ch = ch.get_next_sibling ()) {
                    var t = ch as Gtk.ToggleButton;
                    if (t != null && t.get_data<string> ("nogit-wt-color") == v.color && !t.active) {
                        t.active = true;
                    }
                }
            });
        }

        private static void bind_options (Gtk.Builder builder, NewWorktreeViewModel vm) {
            var sub = builder.get_object ("nw_submodules_check") as Gtk.CheckButton;
            if (sub != null) {
                vm.bind_property ("has-submodules", sub, "visible", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("init-submodules", sub, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            var copy = builder.get_object ("nw_copy_check") as Gtk.CheckButton;
            if (copy != null) {
                vm.bind_property ("show-copy-files", copy, "visible", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("copy-files", copy, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                copy.label = copy_label (vm.session.worktrees.copy_patterns ());
            }
        }

        /** "Copy untracked local files: .env, .vscode/". */
        public static string copy_label (Gee.List<string> patterns) {
            /* TRANSLATORS: New Worktree dialog option; %s is a list such as ".env, .vscode/". */
            return _("Copy untracked local files: %s").printf (string.joinv (", ", patterns.to_array ()));
        }

        private static void bind_after (Gtk.Builder builder, NewWorktreeViewModel vm, WeakObjectRef vm_ref) {
            WorktreeAfterCreate[] values = {
                WorktreeAfterCreate.SWITCH_HERE, WorktreeAfterCreate.NEW_WINDOW, WorktreeAfterCreate.STAY
            };
            for (int i = 0; i < AFTER_IDS.length; i++) {
                var cb = builder.get_object (AFTER_IDS[i]) as Gtk.CheckButton;
                if (cb == null) {
                    continue;
                }
                cb.active = vm.after == values[i];
                WorktreeAfterCreate val = values[i];
                cb.toggled.connect ((b) => {
                    var v = vm_ref.get_obj () as NewWorktreeViewModel;
                    if (v != null && b.active) {
                        v.after = val;
                    }
                });
            }
        }

        private static async void run_create (WeakObjectRef vm_ref, WeakWindowRef win_ref) {
            var v = vm_ref.get_obj () as NewWorktreeViewModel;
            if (v == null || !v.can_create) {
                return;
            }
            // Read the choices first: the suggested folder moves on once the new one is taken.
            var after = v.after;
            var folder = GLib.File.new_for_path (v.path.strip ());
            var outcome = yield v.create ();
            var w = win_ref.get_window ();
            if (outcome == null || !outcome.ok || w == null) {
                return;     // The dialog stays open; the view model's error_message says why.
            }
            var parent = w.get_transient_for ();
            w.close ();
            if (parent != null && after != WorktreeAfterCreate.STAY) {
                yield RepositorySwitch.request (parent, folder, after == WorktreeAfterCreate.NEW_WINDOW);
            }
        }
    }
}
