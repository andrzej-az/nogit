using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Binders for the three Standard-mode AI Agent panels (sessions, conversation, composer)
     * backed by AgentPaneBinder and AgentRepoTabViewModel.
     */
    internal class AgentSessionsPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            var root = ctx.builder.get_object ("%s_panel_sessions".printf (ctx.prefix)) as Gtk.Widget;
            if (root != null) {
                root.add_css_class ("sg-pane-recessed");
            }
            AgentPanelBinding.bind_if_ready (ctx);
        }
    }

    internal class AgentConversationPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            string p = ctx.prefix;
            var root = ctx.builder.get_object ("%s_panel_conversation".printf (p)) as Gtk.Widget;
            if (root != null) {
                root.add_css_class ("sg-pane");
            }
            ViewHelpers.convert_to_subtoolbar (ctx.builder, "%s_conversation_toolbar".printf (p), null, null, false);
            AgentPanelBinding.bind_if_ready (ctx);
        }
    }

    internal class AgentComposerPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            string p = ctx.prefix;
            var root = ctx.builder.get_object ("%s_panel_composer".printf (p)) as Gtk.Widget;
            if (root != null) {
                root.add_css_class ("sg-pane-recessed");
            }
            var prompt_scroll = ctx.builder.get_object ("%s_prompt_scroll".printf (p)) as Gtk.Widget;
            if (prompt_scroll != null) {
                prompt_scroll.set_vexpand (true);
            }
            AgentPanelBinding.bind_if_ready (ctx);
        }
    }

    private class AgentPanelBinding : GLib.Object {

        public static void bind_if_ready (PanelContext ctx) {
            if (ctx.agents_tab_vm == null || ctx.window == null) {
                return;
            }
            string p = ctx.prefix;
            if (ctx.builder.get_object ("%s_panel_sessions".printf (p)) == null
                || ctx.builder.get_object ("%s_panel_conversation".printf (p)) == null
                || ctx.builder.get_object ("%s_panel_composer".printf (p)) == null) {
                return;
            }
            string data_key = "nogit-agent-pane-%s".printf (p);
            if (ctx.window.get_data<AgentPaneWidgets> (data_key) != null) {
                return;
            }
            var bound = AgentPaneBinder.widgets_from_builder (ctx.builder, p);
            AgentPaneBinder.bind (ctx.window, bound, ctx.agents_tab_vm);
            AgentPaneBinder.install_actions (ctx.window, ctx.repo_actions, ctx.view_actions, ctx.agents_tab_vm, bound);
            // Window data, so the three agent panels bind the pane once. Registered with
            // WindowAttachments: View.detach clears it, so a re-hosted window (repository or type
            // switch) binds the new view's pane instead of keeping the old one.
            ctx.window.set_data (data_key, bound);
            WindowAttachments.of (ctx.window).track_data (data_key);
        }
    }
}
