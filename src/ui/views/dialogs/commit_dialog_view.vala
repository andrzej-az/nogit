using NoGit.Core;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Commit dialog view: binds dialogs_workflow.ui#dialog_commit to a CommitDialogViewModel.
     * All state (mode, checked files, message, summary, button sensitivity) lives in the view model.
     */
    public class CommitDialogView : View {
        public CommitDialogViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new CommitDialogViewModel (
                SampleRepository.commit_local_entries (),
                SampleRepository.commit_staged_entries ()
            );
            bind_widgets (builder, window, view_model);
        }

        /* Static on purpose: closures created here must not capture the view (see View). */
        private static void bind_widgets (Gtk.Builder builder, Gtk.Window window, CommitDialogViewModel vm) {
            var radio_staged = builder.get_object ("commit_radio_staged") as Gtk.CheckButton;
            var count_lbl = builder.get_object ("commit_count_label") as Gtk.Label;
            var files_list = builder.get_object ("commit_files_list") as Gtk.ListBox;
            var msg_view = builder.get_object ("commit_message_view") as Gtk.TextView;
            var ok_btn = builder.get_object ("commit_ok_btn") as Gtk.Button;
            var push_btn = builder.get_object ("commit_push_btn") as Gtk.Button;
            var more_chk = builder.get_object ("commit_more_options_check") as Gtk.CheckButton;
            var more_rev = builder.get_object ("commit_more_options_revealer") as Gtk.Revealer;

            window.insert_action_group ("dialog", vm.actions);

            if (files_list != null) {
                files_list.bind_model (vm.files, create_file_row);
                reselect_first_row_on_change (vm.files, files_list);
                Widgets.select_row (files_list, 0);
            }
            if (count_lbl != null) {
                vm.bind_property ("summary-text", count_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (ok_btn != null) {
                vm.bind_property ("can-commit", ok_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            }
            if (push_btn != null) {
                vm.bind_property ("can-commit", push_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            }
            if (radio_staged != null) {
                vm.bind_property (
                    "staged-mode", radio_staged, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (msg_view != null) {
                forward_message (msg_view.get_buffer (), vm);
            }
            if (more_chk != null) {
                vm.bind_property (
                    "more-options", more_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            if (more_rev != null) {
                vm.bind_property ("more-options", more_rev, "reveal-child", GLib.BindingFlags.SYNC_CREATE);
            }

            ViewHelpers.wire_close_button (builder, "commit_cancel_btn", window);
            ViewHelpers.wire_close_button (builder, "commit_ok_btn", window);
            ViewHelpers.wire_close_button (builder, "commit_push_btn", window);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        /*
         * Each closure gets its own helper so it captures only what it needs: closures created
         * in one Vala scope share a block, and a shared block would let the files store's
         * handler keep the view model alive (vm -> files -> handler -> block -> vm).
         */
        private static void reselect_first_row_on_change (GLib.ListModel files, Gtk.ListBox list) {
            var list_ref = new WeakObjectRef (list);
            files.items_changed.connect (() => {
                Widgets.select_row (list_ref.get_obj () as Gtk.ListBox, 0);
            });
        }

        /* Weak: the buffer may outlive the dialog until GTK's idle work is done. */
        private static void forward_message (Gtk.TextBuffer buffer, CommitDialogViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            buffer.changed.connect ((b) => {
                var target = vm_ref.get_obj () as CommitDialogViewModel;
                if (target == null) {
                    return;
                }
                Gtk.TextIter start_iter;
                Gtk.TextIter end_iter;
                b.get_bounds (out start_iter, out end_iter);
                target.message = b.get_text (start_iter, end_iter, false);
            });
        }

        private static Gtk.Widget create_file_row (GLib.Object obj) {
            var item = (CommitFileItem) obj;
            var row = new Gtk.ListBoxRow ();
            if (item.position % 2 == 1) {
                row.add_css_class ("sg-row-alt");
            }
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);

            var chk = new Gtk.CheckButton ();
            item.bind_property (
                "checked", chk, "active",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
            );
            box.append (chk);

            string icon_name = icon_for_status (item.status);
            var img = new Gtk.Image.from_icon_name (icon_name);
            img.set_pixel_size (14);
            img.add_css_class ("sg-commit-file-icon");
            box.append (img);

            box.append (Widgets.make_label (item.name, null, 0.0f, true, Pango.EllipsizeMode.END));
            box.append (Widgets.make_label (
                item.relative_dir, "sg-muted", 0.0f, false, Pango.EllipsizeMode.END, false, 190
            ));

            row.set_child (box);
            return row;
        }

        private static string icon_for_status (FileStatus status) {
            switch (status) {
                case FileStatus.ADDED:
                    return "sg-file-added-symbolic";
                case FileStatus.UNTRACKED:
                    return "sg-file-untracked-symbolic";
                case FileStatus.DELETED:
                case FileStatus.RENAMED:
                    return "sg-file-removed-symbolic";
                case FileStatus.UNMERGED:
                    return "sg-file-conflict-symbolic";
                default:
                    return "sg-file-modified-symbolic";
            }
        }
    }
}
