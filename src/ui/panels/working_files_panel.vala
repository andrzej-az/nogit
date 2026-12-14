using NoGit.ViewModels;

namespace NoGit.UI {

    /** Binds the unified Working Files (unstaged + staged) panel fragment to WorkingTreeViewModel. */
    internal class WorkingFilesPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            string p = ctx.prefix;
            ViewHelpers.convert_to_subtoolbar (
                ctx.builder,
                "%s_files_toolbar".printf (p),
                "%s_files_title_label".printf (p),
                null,
                true
            );

            if (ctx.working_tree_vm == null) {
                return;
            }

            var files_list = ctx.builder.get_object ("%s_files_list".printf (p)) as Gtk.ListView;
            var staged_list = ctx.builder.get_object ("%s_staged_list".printf (p)) as Gtk.ListView;
            var filter = ctx.builder.get_object ("%s_file_filter_entry".printf (p)) as Gtk.SearchEntry;
            MainMenus.ensure_loaded (ctx.builder);
            var menu = ctx.builder.get_object ("files_context_menu") as GLib.MenuModel;

            if (ctx.changes_vm != null) {
                StatusLists.bind (files_list, staged_list, filter, ctx.working_tree_vm, ctx.changes_vm, menu);
            }

            bind_filter_toggle (ctx, "%s_files_regex_btn".printf (p), "regex-filter");
            bind_filter_toggle (ctx, "%s_files_filter_modified".printf (p), "show-modified");
            bind_filter_toggle (ctx, "%s_files_filter_added".printf (p), "show-added");
            bind_filter_toggle (ctx, "%s_files_filter_removed".printf (p), "show-removed");
            bind_filter_toggle (ctx, "%s_files_filter_untracked".printf (p), "show-untracked");
            bind_filter_toggle (ctx, "%s_files_filter_conflicts".printf (p), "show-conflicts");
            bind_regex_error_style (filter, ctx.working_tree_vm);

            var count = ctx.builder.get_object ("%s_files_count_label".printf (p)) as Gtk.Label;
            if (count != null) {
                var count_ref = new WeakObjectRef (count);
                var wt_ref = new WeakObjectRef (ctx.working_tree_vm);
                GLib.ListModel[] models = { ctx.working_tree_vm.unstaged, ctx.working_tree_vm.staged };
                foreach (var m in models) {
                    m.items_changed.connect (() => {
                        update_count (count_ref.get_obj () as Gtk.Label, wt_ref.get_obj () as WorkingTreeViewModel);
                    });
                }
                update_count (count, ctx.working_tree_vm);
            }

            // Files beyond the list limit (ignored files are not listed or counted yet).
            var hidden = ctx.builder.get_object ("%s_files_hidden_label".printf (p)) as Gtk.Label;
            if (hidden != null) {
                ctx.working_tree_vm.bind_property ("hidden-text", hidden, "label", GLib.BindingFlags.SYNC_CREATE);
                ctx.working_tree_vm.bind_property (
                    "hidden-text",
                    hidden,
                    "visible",
                    GLib.BindingFlags.SYNC_CREATE,
                    non_empty_string
                );
            }
        }

        private static void update_count (Gtk.Label? label, WorkingTreeViewModel? wt) {
            if (label != null && wt != null) {
                uint unstaged = wt.unstaged.get_n_items () + wt.unstaged_hidden;
                uint staged = wt.staged.get_n_items () + wt.staged_hidden;
                /* TRANSLATORS: counts of unstaged and staged files in the Working Files panel header. */
                label.set_label (_("%u Working Tree · %u Staged").printf (unstaged, staged));
            }
        }

        private static void bind_filter_toggle (PanelContext ctx, string widget_id, string prop_name) {
            var btn = ctx.builder.get_object (widget_id) as Gtk.ToggleButton;
            if (btn != null && ctx.working_tree_vm != null) {
                ctx.working_tree_vm.bind_property (
                    prop_name, btn, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
        }

        /* Red filter entry while the regex filter's pattern does not compile (it matches as plain text). */
        private static void bind_regex_error_style (Gtk.SearchEntry? filter, WorkingTreeViewModel vm) {
            if (filter == null) {
                return;
            }
            var entry_ref = new WeakObjectRef (filter);
            var vm_ref = new WeakObjectRef (vm);
            vm.notify["filter-regex-invalid"].connect (() => {
                apply_regex_error_style (entry_ref.get_obj () as Gtk.Widget, vm_ref.get_obj () as WorkingTreeViewModel);
            });
            apply_regex_error_style (filter, vm);
        }

        private static void apply_regex_error_style (Gtk.Widget? entry, WorkingTreeViewModel? vm) {
            if (entry == null || vm == null) {
                return;
            }
            if (vm.filter_regex_invalid) {
                entry.add_css_class ("error");
                entry.set_tooltip_text (_("Not a valid regular expression; matching as plain text"));
            } else {
                entry.remove_css_class ("error");
                entry.set_tooltip_text (null);
            }
        }

        private static bool non_empty_string (GLib.Binding binding, GLib.Value from, ref GLib.Value to) {
            string? s = from.get_string ();
            to.set_boolean (s != null && s != "");
            return true;
        }
    }
}
