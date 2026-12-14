using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    public interface NetworkAvailability : GLib.Object {
        public abstract bool network_available { get; }
        public abstract bool network_metered { get; }
        public signal void network_changed ();
    }

    public class GioNetworkAvailability : GLib.Object, NetworkAvailability {
        private GLib.NetworkMonitor monitor;
        private ulong sig_id = 0;

        public bool network_available { get { return monitor.network_available; } }
        public bool network_metered { get { return monitor.network_metered; } }

        public GioNetworkAvailability (GLib.NetworkMonitor? monitor = null) {
            this.monitor = monitor ?? GLib.NetworkMonitor.get_default ();
            sig_id = this.monitor.network_changed.connect ((available) => {
                network_changed ();
            });
        }

        public override void dispose () {
            if (sig_id != 0) {
                monitor.disconnect (sig_id);
                sig_id = 0;
            }
            base.dispose ();
        }
    }

    public interface AutoFetchTimerFactory : GLib.Object {
        public abstract uint schedule (uint interval_ms, owned GLib.SourceFunc callback);
        public abstract void cancel (uint id);
    }

    private class GLibAutoFetchTimerFactory : GLib.Object, AutoFetchTimerFactory {
        public uint schedule (uint interval_ms, owned GLib.SourceFunc callback) {
            return GLib.Timeout.add (interval_ms, (owned) callback);
        }

        public void cancel (uint id) {
            if (id != 0) {
                GLib.Source.remove (id);
            }
        }
    }

    /**
     * Manages one periodic non-interactive `fetch --all --prune` timer per open
     * {@link RepositorySession} that has at least one visible window.
     */
    public class AutoFetchService : GLib.Object {
        private class SessionState : GLib.Object {
            public GLib.WeakRef session_ref;
            public int window_count = 0;
            public uint timer_id = 0;
            public bool in_flight = false;

            public SessionState (RepositorySession session) {
                this.session_ref = GLib.WeakRef (session);
            }
        }

        private SettingsService settings;
        private JobQueue job_queue;
        private NetworkAvailability network;
        private AutoFetchTimerFactory timer_factory;
        private Gee.HashMap<string, SessionState> states = new Gee.HashMap<string, SessionState> ();
        private ulong settings_sig = 0;
        private ulong net_sig = 0;
        private bool shut_down = false;

        public AutoFetchService (
            SettingsService settings,
            JobQueue job_queue,
            NetworkAvailability? network = null,
            AutoFetchTimerFactory? timer_factory = null
        ) {
            this.settings = settings;
            this.job_queue = job_queue;
            this.network = network ?? new GioNetworkAvailability ();
            this.timer_factory = timer_factory ?? new GLibAutoFetchTimerFactory ();

            settings_sig = settings.notify["auto-fetch-minutes"].connect (reschedule_all);
            net_sig = this.network.network_changed.connect (on_network_changed);
        }

        public void window_opened (RepositorySession session) {
            if (shut_down || session.closed) {
                return;
            }
            var st = states.get (session.repo_key);
            if (st == null) {
                st = new SessionState (session);
                states.set (session.repo_key, st);
            }
            st.window_count++;
            reschedule (session.repo_key, st);
        }

        public void window_closed (RepositorySession session) {
            var st = states.get (session.repo_key);
            if (st == null) {
                return;
            }
            st.window_count--;
            if (st.window_count <= 0) {
                cancel_timer (st);
                states.unset (session.repo_key);
            }
        }

        /* Test hook: runs one auto-fetch now instead of waiting for the timer. */
        public async bool trigger_now (RepositorySession session) {
            if (shut_down || session.closed) {
                return false;
            }
            var st = states.get (session.repo_key);
            if (st == null || st.window_count <= 0 || st.in_flight) {
                return false;
            }
            return yield run_for_session (session, st);
        }

        public void shutdown () {
            shut_down = true;
            if (settings_sig != 0) {
                settings.disconnect (settings_sig);
                settings_sig = 0;
            }
            if (net_sig != 0) {
                network.disconnect (net_sig);
                net_sig = 0;
            }
            foreach (var st in states.values) {
                cancel_timer (st);
            }
            states.clear ();
        }

        private void on_network_changed () {
            if (network.network_available && !network.network_metered) {
                reschedule_all ();
            }
        }

        private void reschedule_all () {
            var keys = new Gee.ArrayList<string> ();
            keys.add_all (states.keys);
            foreach (string k in keys) {
                var st = states.get (k);
                if (st != null) {
                    reschedule (k, st);
                }
            }
        }

        private void reschedule (string repo_key, SessionState st) {
            cancel_timer (st);
            if (shut_down || st.window_count <= 0) {
                return;
            }
            int mins = settings.auto_fetch_minutes;
            if (mins <= 0) {
                return;
            }
            uint ms = (uint) mins * 60 * 1000;
            var self_ref = GLib.WeakRef (this);
            string key_copy = repo_key;
            st.timer_id = timer_factory.schedule (ms, () => {
                var self = self_ref.get () as AutoFetchService;
                if (self != null) {
                    self.on_timer_tick (key_copy);
                }
                return GLib.Source.CONTINUE;
            });
        }

        private void cancel_timer (SessionState st) {
            if (st.timer_id != 0) {
                timer_factory.cancel (st.timer_id);
                st.timer_id = 0;
            }
        }

        private void on_timer_tick (string repo_key) {
            var st = states.get (repo_key);
            if (st == null) {
                return;
            }
            var session = st.session_ref.get () as RepositorySession;
            if (session == null || session.closed) {
                cancel_timer (st);
                states.unset (repo_key);
                return;
            }
            if (st.window_count <= 0 || st.in_flight || settings.auto_fetch_minutes <= 0) {
                return;
            }
            run_for_session.begin (session, st);
        }

        private async bool run_for_session (RepositorySession session, SessionState st) {
            if (!network.network_available || network.network_metered) {
                return false;
            }
            if (job_queue.has_network_job (session.repo_key)) {
                return false;
            }
            if (!has_remotes (session)) {
                return false;
            }
            var ops = session.operations;
            if (ops == null) {
                return false;
            }
            st.in_flight = true;
            var req = new FetchRequest () { prune = true };
            var outcome = yield ops.fetch (req, null, false, true, false);
            st.in_flight = false;
            if (!session.closed) {
                if (outcome.ok) {
                    session.background_note = null;
                } else if (outcome.error != null) {
                    session.background_note = format_background_error (outcome.error);
                }
            }
            return outcome.ok;
        }

        private static bool has_remotes (RepositorySession session) {
            if (session.config == null) {
                return false;
            }
            foreach (var e in session.config.entries) {
                if (e.key.has_prefix ("remote.") && e.key.has_suffix (".url")
                    && e.value != null && e.value.strip () != "") {
                    return true;
                }
            }
            return false;
        }

        public static string format_background_error (GLib.Error err) {
            if (err is GitError.AUTH_FAILED) {
                return "Auto-fetch failed: authentication required";
            }
            if (err is GitError.HOST_KEY) {
                return "Auto-fetch failed: host key not trusted";
            }
            if (err is GitError.NETWORK) {
                return "Auto-fetch failed: network unreachable";
            }
            return "Auto-fetch failed: %s".printf (ErrorMapper.summary_of (err.message ?? "error"));
        }
    }
}
