using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Binds the History accordion sidebar (My History branches, All Branches + Tags, Stashes,
     * Reflog, Recyclable Commits, and Agents session shortcuts).
     */
    internal class HistorySidebarPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            string p = ctx.prefix;
            if (ctx.branches_vm != null) {
                PanelRows.bind_local_branches (
                    ctx.builder.get_object ("%s_branches_list".printf (p)) as Gtk.ListView,
                    ctx.branches_vm,
                    false
                );
                PanelRows.bind_all_refs (
                    ctx.builder.get_object ("%s_all_refs_list".printf (p)) as Gtk.ListView,
                    ctx.branches_vm
                );
                PanelRows.bind_stashes (
                    ctx.builder.get_object ("%s_stashes_list".printf (p)) as Gtk.ListView,
                    ctx.branches_vm
                );
            }
            if (ctx.reflog_vm != null) {
                PanelRows.bind_reflog (
                    ctx.builder.get_object ("%s_reflog_list".printf (p)) as Gtk.ListView,
                    ctx.reflog_vm
                );
                PanelRows.bind_recyclable_tips (
                    ctx.builder.get_object ("%s_recyclable_list".printf (p)) as Gtk.ListView,
                    ctx.reflog_vm
                );
            }
            var reflog_all_btn = ctx.builder.get_object ("%s_reflog_show_all_btn".printf (p)) as Gtk.Button;
            if (reflog_all_btn != null) {
                var btn_ref = new WeakObjectRef (reflog_all_btn);
                reflog_all_btn.clicked.connect (() => {
                    var b = btn_ref.get_obj () as Gtk.Widget;
                    if (b != null) {
                        b.activate_action_variant ("repo.show_reflog", new GLib.Variant.string ("HEAD"));
                    }
                });
            }
            if (ctx.agents_tab_vm != null) {
                var hist_list = ctx.builder.get_object ("%s_agents_list".printf (p)) as Gtk.ListBox;
                if (hist_list != null) {
                    var tab_ref = new WeakObjectRef (ctx.agents_tab_vm);
                    var stack = ctx.builder.get_object ("main_mode_stack") as Gtk.Stack;
                    var stack_ref = new WeakObjectRef (stack);
                    hist_list.bind_model (ctx.agents_tab_vm.sessions, (item) => {
                        return AgentPaneBinder.create_session_row (item as AgentSessionViewModel);
                    });
                    hist_list.row_activated.connect ((row) => {
                        var t = tab_ref.get_obj () as AgentRepoTabViewModel;
                        var st = stack_ref.get_obj () as Gtk.Stack;
                        int idx = row.get_index ();
                        if (t != null && idx >= 0 && (uint) idx < t.sessions.get_n_items ()) {
                            t.selected_session = t.sessions.get_item ((uint) idx) as AgentSessionViewModel;
                        }
                        if (st != null) {
                            st.set_visible_child_name ("page_agents");
                        }
                    });
                }
            }
        }
    }
}
