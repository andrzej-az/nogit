using NoGit.Core;
using NoGit.ViewModels;

namespace NoGit.UI {

    /** Standalone multi-repository AI Agent window (`tool_agent_window.ui`). */
    public class AgentWindowView : View {
        public AgentWindowViewModel? window_vm { get; private set; }
        public AgentRepoTabViewModel? active_tab_vm {
            get { return (window_vm != null) ? window_vm.selected_tab : null; }
        }
        private Gee.ArrayList<AgentPaneWidgets> bound_panes = new Gee.ArrayList<AgentPaneWidgets> ();

        protected override void configure () {
            var session = context.session;
            var services = context.services;
            window_vm = new AgentWindowViewModel (services.agents, services.settings, session);
            if (!context.demo) {
                // Ensure any other repos with open sessions get a tab as well
                foreach (string rk in services.agents.known_repo_keys ()) {
                    if (rk != session.repo_key) {
                        var s = services.sessions.lookup (rk);
                        if (s != null) {
                            window_vm.open_or_select_repo (s);
                        }
                    }
                }
            }
            window_vm.open_or_select_repo (session);
            configure_agent_window (builder, window, repo_actions, view_actions, window_vm, context.demo, bound_panes);
        }

        protected override void cleanup () {
            bound_panes.clear ();
            if (window_vm != null) {
                window_vm.dispose_vm ();
                window_vm = null;
            }
        }

        internal static void configure_agent_window (
            Gtk.Builder builder,
            Gtk.Window window,
            GLib.SimpleActionGroup repo_actions,
            GLib.SimpleActionGroup view_actions,
            AgentWindowViewModel wvm,
            bool is_demo,
            Gee.ArrayList<AgentPaneWidgets>? bound_panes = null
        ) {
            var nb = builder.get_object ("agent_repo_tabs") as Gtk.Notebook;
            var primary_tab = wvm.selected_tab;
            if (primary_tab == null) {
                return;
            }

            if (nb != null && !is_demo && nb.get_n_pages () >= 2) {
                // Remove placeholder odyssey tab when running on live repositories
                nb.remove_page (0);
            } else if (nb != null && is_demo && nb.get_n_pages () >= 2) {
                // Wire demo odyssey list cleanly if present
                var odyssey_list = builder.get_object ("agent_odyssey_sessions_list") as Gtk.ListBox;
                var ody_sessions = new Gee.ArrayList<NoGit.Fixtures.AgentSession> ();
                foreach (var s in NoGit.Fixtures.SampleData.agent_sessions ()) {
                    if (s.repo == "odyssey") {
                        ody_sessions.add (s);
                    }
                }
                Widgets.populate_agent_sessions_list (odyssey_list, ody_sessions);
            }

            var w = AgentPaneBinder.widgets_from_builder (builder, "agent");
            AgentPaneBinder.bind (window, w, primary_tab);
            AgentPaneBinder.install_actions (window, repo_actions, view_actions, primary_tab, w);
            if (bound_panes != null) {
                bound_panes.add (w);
            }

            if (nb != null) {
                int main_page_idx = is_demo ? 1 : 0;
                var tab_lbl = get_tab_title_label (nb, main_page_idx);
                if (tab_lbl != null) {
                    primary_tab.bind_property ("tab-title", tab_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
                }
                for (uint i = 0; i < wvm.tabs.get_n_items (); i++) {
                    var t = wvm.tabs.get_item (i) as AgentRepoTabViewModel;
                    if (t != null && t != primary_tab) {
                        var dyn_w = append_repo_tab (nb, window, t);
                        if (bound_panes != null) {
                            bound_panes.add (dyn_w);
                        }
                    }
                }
                nb.set_current_page (main_page_idx);
            }

            var close_tab_act = new GLib.SimpleAction ("close_tab", null);
            var wvm_ref = new WeakObjectRef (wvm);
            var nb_ref = new WeakObjectRef (nb);
            close_tab_act.activate.connect (() => {
                var n = nb_ref.get_obj () as Gtk.Notebook;
                var vm = wvm_ref.get_obj () as AgentWindowViewModel;
                if (n != null && vm != null && n.get_n_pages () > 1) {
                    int pg = n.get_current_page ();
                    if (pg > 0) {
                        n.remove_page (pg);
                    }
                }
            });
            view_actions.add_action (close_tab_act);

            var status_act = builder.get_object ("agent_status_activity_label") as Gtk.Label;
            var status_det = builder.get_object ("agent_status_detail_label") as Gtk.Label;
            var status_wt = builder.get_object ("agent_status_worktree_label") as Gtk.Label;
            if (status_act != null) {
                primary_tab.bind_property ("status-activity-text", status_act, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (status_det != null) {
                primary_tab.bind_property ("status-bar-text", status_det, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (status_wt != null) {
                var wt_ref = new WeakObjectRef (status_wt);
                var pt_ref = new WeakObjectRef (primary_tab);
                primary_tab.notify["selected-session"].connect (() => {
                    var l = wt_ref.get_obj () as Gtk.Label;
                    var t = pt_ref.get_obj () as AgentRepoTabViewModel;
                    if (l != null && t != null) {
                        string wt = (t.selected_session != null) ? t.selected_session.worktree_label : "";
                        /* TRANSLATORS: %s is the agent worktree path or label. */
                        l.set_label (wt != "" ? _("Worktree: %s").printf (wt) : "");
                    }
                });
                string wt = (primary_tab.selected_session != null) ? primary_tab.selected_session.worktree_label : "";
                /* TRANSLATORS: %s is the agent worktree path or label. */
                status_wt.set_label (wt != "" ? _("Worktree: %s").printf (wt) : "");
            }
        }

        private static Gtk.Label? get_tab_title_label (Gtk.Notebook nb, int page_idx) {
            var pg = nb.get_nth_page (page_idx);
            var tab_w = (pg != null) ? (nb.get_tab_label (pg) as Gtk.Box) : null;
            if (tab_w == null) {
                return null;
            }
            Gtk.Widget? ch = tab_w.get_first_child ();
            while (ch != null) {
                if (ch is Gtk.Label) {
                    return ch as Gtk.Label;
                }
                ch = ch.get_next_sibling ();
            }
            return null;
        }

        private static AgentPaneWidgets append_repo_tab (
            Gtk.Notebook nb,
            Gtk.Window window,
            AgentRepoTabViewModel tab
        ) {
            Gtk.Widget page;
            AgentPaneWidgets w;
            AgentPaneBinder.build_dynamic_pane (out page, out w);
            AgentPaneBinder.bind (window, w, tab);

            var lbl = new Gtk.Label (tab.tab_title);
            tab.bind_property ("tab-title", lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            nb.append_page (page, lbl);
            return w;
        }
    }
}
