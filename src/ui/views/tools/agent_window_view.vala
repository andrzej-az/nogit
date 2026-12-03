using NoGit.Fixtures;

namespace NoGit.UI {

    /** Standalone AI agent window with one tab per repository. */
    public class AgentWindowView : View {

        protected override void configure () {
            configure_agent_window (builder);
        }

        internal static void configure_agent_window (Gtk.Builder builder) {
            var odyssey_sessions = new Gee.ArrayList<AgentSession> ();
            var features_sessions = new Gee.ArrayList<AgentSession> ();
            foreach (var s in SampleData.agent_sessions ()) {
                if (s.repo == "odyssey") {
                    odyssey_sessions.add (s);
                } else if (s.repo == "features-odyssey") {
                    features_sessions.add (s);
                }
            }

            Widgets.populate_agent_sessions_list (
                builder.get_object ("agent_odyssey_sessions_list") as Gtk.ListBox,
                odyssey_sessions
            );
            if (odyssey_sessions.size > 0) {
                Widgets.populate_agent_log_box (
                    builder.get_object ("agent_odyssey_log_box") as Gtk.Box,
                    odyssey_sessions.get (0)
                );
            }

            Widgets.populate_agent_sessions_list (
                builder.get_object ("agent_sessions_list") as Gtk.ListBox,
                features_sessions
            );
            if (features_sessions.size > 0) {
                Widgets.populate_agent_log_box (
                    builder.get_object ("agent_log_box") as Gtk.Box,
                    features_sessions.get (0)
                );
            }
        }
    }
}
