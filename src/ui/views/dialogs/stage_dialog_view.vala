using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Stage Changes dialog (`stage_view` in `dialogs_workflow.ui`) bound to {@link StageDialogViewModel}.
     */
    public class StageDialogView : View {
        protected override bool owns_title { get { return true; } }

        public StageDialogViewModel? view_model { get; private set; }

        private class SyncFlag : GLib.Object {
            public bool updating = false;
        }

        protected override void configure () {
            var session = context.session;
            view_model = new StageDialogViewModel (session);
            if (session.operations != null) {
                OperationFeedback.attach (window, session.operations);
            }
            /* TRANSLATORS: %s is the repository name. */
            window.set_title (_("Stage Changes — %s").printf (view_model.repository_name));

            var count_lbl = builder.get_object ("stage_view_count_label") as Gtk.Label;
            if (count_lbl != null) {
                view_model.bind_property ("count-text", count_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var preview_lbl = builder.get_object ("stage_view_preview_label") as Gtk.Label;
            if (preview_lbl != null) {
                view_model.bind_property ("preview-title", preview_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }

            bind_files_list (builder, view_model);
            bind_preview (builder, view_model);
            bind_footer (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind_files_list (Gtk.Builder builder, StageDialogViewModel vm) {
            var list = builder.get_object ("stage_view_files_list") as Gtk.ListView;
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            var vm_ref = new WeakObjectRef (vm);
            var sel = new Gtk.SingleSelection (vm.files);
            sel.autoselect = false;
            sel.can_unselect = true;

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = new Widgets.FileRowSlot (90, -1, 190, true, true, false);
                Widgets.attach_file_row_slot (item, slot);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = Widgets.file_row_slot_of (item);
                var r = item.get_item () as StageFileRow;
                if (slot == null || r == null) {
                    return;
                }
                slot.bind_values (r.name, r.state_text, r.relative_dir, null, r.position % 2 == 1);
                if (slot.check != null) {
                    var r_ref = new WeakObjectRef (r);
                    slot.check_binding = r.bind_property ("checked", slot.check, "active", GLib.BindingFlags.SYNC_CREATE);
                    slot.check_toggled_id = slot.check.toggled.connect ((btn) => {
                        var v = vm_ref.get_obj () as StageDialogViewModel;
                        var sr = r_ref.get_obj () as StageFileRow;
                        if (v != null && sr != null) {
                            v.set_row_checked (sr, btn.get_active ());
                        }
                    });
                }
            });
            factory.unbind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = Widgets.file_row_slot_of (item);
                if (slot == null) {
                    return;
                }
                if (slot.check_binding != null) {
                    slot.check_binding.unbind ();
                    slot.check_binding = null;
                }
                if (slot.check_toggled_id != 0 && slot.check != null) {
                    slot.check.disconnect (slot.check_toggled_id);
                    slot.check_toggled_id = 0;
                }
            });
            list.set_factory (factory);
            list.set_model (sel);

            var sel_ref = new WeakObjectRef (sel);
            sel.notify["selected"].connect (() => {
                var v = vm_ref.get_obj () as StageDialogViewModel;
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                if (v == null || s == null) {
                    return;
                }
                uint pos = s.get_selected ();
                if (pos != Gtk.INVALID_LIST_POSITION && pos < v.files.get_n_items ()) {
                    var item = v.files.get_item (pos) as StageFileRow;
                    if (item != null && item != v.selected) {
                        v.selected = item;
                    }
                }
            });

            vm.notify["selected"].connect (() => {
                var v = vm_ref.get_obj () as StageDialogViewModel;
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                if (v == null || s == null) {
                    return;
                }
                sync_selected_row (s, v);
            });
            sync_selected_row (sel, vm);
        }

        private static void sync_selected_row (Gtk.SingleSelection sel, StageDialogViewModel vm) {
            uint pos = 0;
            if (vm.selected != null && vm.files.find (vm.selected, out pos)) {
                if (sel.get_selected () != pos) {
                    sel.set_selected (pos);
                }
            }
        }

        private static void bind_preview (Gtk.Builder builder, StageDialogViewModel vm) {
            var tv = builder.get_object ("stage_view_diff_preview") as Gtk.TextView;
            if (tv == null) {
                return;
            }
            var tv_ref = new WeakObjectRef (tv);
            var vm_ref = new WeakObjectRef (vm);
            vm.notify["preview-diff"].connect (() => {
                var t = tv_ref.get_obj () as Gtk.TextView;
                var v = vm_ref.get_obj () as StageDialogViewModel;
                if (t != null && v != null) {
                    Widgets.populate_unified_diff_view (t, v.preview_diff);
                }
            });
            Widgets.populate_unified_diff_view (tv, vm.preview_diff);
        }

        private static void bind_footer (Gtk.Builder builder, Gtk.Window window, StageDialogViewModel vm) {
            ViewHelpers.wire_close_button (builder, "stage_view_cancel_btn", window);

            var select_all = builder.get_object ("stage_view_select_all") as Gtk.CheckButton;
            if (select_all != null) {
                var sync = new SyncFlag ();
                var vm_ref = new WeakObjectRef (vm);
                var chk_ref = new WeakObjectRef (select_all);
                select_all.set_active (vm.all_checked);
                vm.notify["all-checked"].connect (() => {
                    var v = vm_ref.get_obj () as StageDialogViewModel;
                    var btn = chk_ref.get_obj () as Gtk.CheckButton;
                    if (v == null || btn == null || sync.updating) {
                        return;
                    }
                    sync.updating = true;
                    btn.set_active (v.all_checked);
                    sync.updating = false;
                });
                select_all.toggled.connect ((btn) => {
                    if (sync.updating) {
                        return;
                    }
                    var v = vm_ref.get_obj () as StageDialogViewModel;
                    if (v != null) {
                        sync.updating = true;
                        v.check_all (btn.get_active ());
                        sync.updating = false;
                    }
                });
            }

            var stage_btn = builder.get_object ("stage_view_stage_btn") as Gtk.Button;
            if (stage_btn != null) {
                vm.bind_property ("can-stage", stage_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                var vm_ref = new WeakObjectRef (vm);
                var win_ref = new WeakWindowRef (window);
                stage_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as StageDialogViewModel;
                    if (v == null) {
                        return;
                    }
                    run_stage_and_close.begin (v, win_ref);
                });
            }
        }

        private static async void run_stage_and_close (StageDialogViewModel vm, WeakWindowRef win_ref) {
            ulong refused_id = vm.refused.connect ((title, message) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    Confirm.inform.begin (w, title, message);
                }
            });
            var outcome = yield vm.stage_checked ();
            vm.disconnect (refused_id);
            if (outcome != null && outcome.ok) {
                var w = win_ref.get_window ();
                if (w != null) {
                    w.close ();
                }
            }
        }
    }
}
