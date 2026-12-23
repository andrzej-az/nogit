using NoGit.Core;

namespace NoGit.Services {

    /**
     * Abstraction for an external AI coding agent CLI (Claude Code, Codex, or test Fake).
     */
    public interface AgentProvider : GLib.Object {
        public abstract AgentProviderId id { get; }
        public abstract AgentProviderDescriptor descriptor { get; }

        /**
         * Explicitly checks whether the provider binary is available (e.g. from Preferences
         * or Agent window). Never called automatically while disabled or during app startup.
         */
        public abstract async AgentProviderDescriptor detect (
            string? custom_path = null,
            GLib.Cancellable? c = null
        );

        public abstract string[] build_command (AgentRunRequest req, string? resolved_binary);

        public virtual void configure_env (AgentRunRequest req, GLib.SubprocessLauncher launcher) {
        }

        public virtual bool supports_stdin_steer () {
            return false;
        }

        public virtual bool writes_initial_prompt_to_stdin (AgentRunRequest req) {
            return false;
        }

        public virtual string? format_steer_input (string message) {
            return null;
        }

        public virtual string? format_initial_input (AgentRunRequest req) {
            return format_steer_input (req.prompt);
        }

        public virtual AgentProcess create_process (AgentRunRequest req, string? resolved_binary) {
            return new AgentProcess (this, req, resolved_binary);
        }

        /**
         * Parses a single NDJSON line from the provider into normalized AgentEvents.
         * May be called on a worker thread when the line exceeds 64 KiB.
         */
        public abstract void parse_output_line (
            string line,
            Gee.List<AgentEvent> out_events,
            ref string? provider_session_id
        );
    }

    public class AgentSandbox : GLib.Object {
        public const string FLATPAK_INFO_PATH = "/.flatpak-info";

        public static bool is_flatpak (string? probe_path = null) {
            string p = probe_path ?? FLATPAK_INFO_PATH;
            return GLib.FileUtils.test (p, GLib.FileTest.EXISTS);
        }
    }

    internal class AgentBinaryProbe : GLib.Object {
        public static async void probe_version (
            AgentProviderDescriptor desc,
            string? custom_path,
            string default_name,
            GLib.Cancellable? c
        ) {
            string? candidate = null;
            if (custom_path != null && custom_path.strip () != "") {
                string raw = custom_path.strip ();
                if (raw.contains ("/")) {
                    if (GLib.FileUtils.test (raw, GLib.FileTest.IS_EXECUTABLE)) {
                        candidate = raw;
                    }
                } else {
                    candidate = GLib.Environment.find_program_in_path (raw);
                }
            } else {
                candidate = GLib.Environment.find_program_in_path (default_name);
            }

            if (candidate == null || candidate == "") {
                desc.available = false;
                desc.resolved_path = null;
                desc.version = null;
                desc.error_message = AgentSandbox.is_flatpak ()
                    ? "Not available in the Flatpak build: agent CLIs are host programs the sandbox can't run"
                    : "Not installed";
                return;
            }

            desc.resolved_path = candidate;
            try {
                var launcher = new GLib.SubprocessLauncher (
                    GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
                );
                foreach (string k in GLib.Environment.list_variables ()) {
                    if (AgentProcess.is_scrubbed_key (k)) {
                        launcher.unsetenv (k);
                    }
                }
                launcher.setenv ("GIT_TERMINAL_PROMPT", "0", true);
                var proc = launcher.spawnv (WindowsLaunch.prepare_argv ({ candidate, "--version" }));
                string? stdout_buf = null;
                string? stderr_buf = null;
                yield proc.communicate_utf8_async (null, c, out stdout_buf, out stderr_buf);
                bool ok = proc.get_successful ();
                string combined = ((stdout_buf ?? "").strip () != "") ? (stdout_buf ?? "").strip () : (stderr_buf ?? "").strip ();
                string first_line = combined.split ("\n")[0].strip ();
                if (ok) {
                    desc.available = true;
                    desc.version = first_line != "" ? first_line : "available";
                    desc.error_message = null;
                } else {
                    desc.available = false;
                    desc.version = null;
                    desc.error_message = first_line != "" ? first_line : "Exited with status %d".printf (proc.get_exit_status ());
                }
            } catch (GLib.Error e) {
                desc.available = false;
                desc.version = null;
                desc.error_message = e.message;
            }
        }

        public static string summarize_json_node (Json.Node? node, int max_chars = 4096) {
            if (node == null) {
                return "";
            }
            string raw;
            if (node.get_node_type () == Json.NodeType.VALUE) {
                raw = node.get_string () ?? "";
            } else {
                var gen = new Json.Generator ();
                gen.pretty = false;
                gen.set_root (node);
                raw = gen.to_data (null) ?? "";
            }
            if (raw.length > max_chars) {
                return raw.substring (0, max_chars) + "...";
            }
            return raw;
        }
    }
}
