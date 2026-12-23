using NoGit.Core;

namespace NoGit.Git {

    public enum CredentialPromptKind {
        USERNAME,
        PASSWORD,
        SSH_PASSPHRASE,
        HOST_KEY_CONFIRM,
        GENERIC
    }

    public class CredentialPromptInfo : GLib.Object {
        public CredentialPromptKind kind { get; construct; }
        public string raw_prompt { get; construct; }
        public string url { get; construct; }
        public string host { get; construct; }
        public string? username { get; construct; }
        public string? key_path { get; construct; }
        public string? key_type { get; construct; }
        public string? fingerprint { get; construct; }
        public bool host_key_changed { get; construct; }

        public CredentialPromptInfo (
            CredentialPromptKind kind,
            string raw_prompt,
            string url = "",
            string host = "",
            string? username = null,
            string? key_path = null,
            string? key_type = null,
            string? fingerprint = null,
            bool host_key_changed = false
        ) {
            Object (
                kind: kind,
                raw_prompt: raw_prompt,
                url: url,
                host: host,
                username: username,
                key_path: key_path,
                key_type: key_type,
                fingerprint: fingerprint,
                host_key_changed: host_key_changed
            );
        }
    }

    /**
     * Pure classifier for `GIT_ASKPASS` and `SSH_ASKPASS` prompt strings.
     */
    public class CredentialPrompt : GLib.Object {

        public static CredentialPromptInfo classify (string raw_prompt) {
            string trimmed = raw_prompt.strip ();
            string lower = trimmed.ascii_down ();

            if ("username for '" in lower) {
                string url = extract_single_quoted_after (trimmed, "for '");
                string host = "";
                string? user = null;
                parse_url_parts (url, out host, out user);
                return new CredentialPromptInfo (
                    CredentialPromptKind.USERNAME, raw_prompt, url, host, user
                );
            }

            if ("password for '" in lower) {
                string url = extract_single_quoted_after (trimmed, "for '");
                string host = "";
                string? user = null;
                parse_url_parts (url, out host, out user);
                return new CredentialPromptInfo (
                    CredentialPromptKind.PASSWORD, raw_prompt, url, host, user
                );
            }

            if ("enter passphrase for key '" in lower) {
                string key_path = extract_single_quoted_after (trimmed, "for key '");
                return new CredentialPromptInfo (
                    CredentialPromptKind.SSH_PASSPHRASE, raw_prompt, "", "", null, key_path
                );
            }

            if ("continue connecting" in lower && ("(yes/no" in lower || "yes/no" in lower)) {
                string host = extract_single_quoted_after (trimmed, "host '");
                string? key_type = null;
                string? fp = null;
                bool changed = "remote host identification has changed" in lower;
                foreach (unowned string ln in trimmed.split ("\n")) {
                    string s = ln.strip ();
                    string s_low = s.ascii_down ();
                    if ("key fingerprint is " in s_low) {
                        int idx = s_low.index_of ("key fingerprint is ");
                        string before = s.substring (0, idx).strip ();
                        if (before != "") {
                            key_type = before;
                        }
                        fp = s.substring (idx + "key fingerprint is ".length).strip ();
                        if (fp.has_suffix (".")) {
                            fp = fp.substring (0, fp.length - 1);
                        }
                    }
                }
                return new CredentialPromptInfo (
                    CredentialPromptKind.HOST_KEY_CONFIRM,
                    raw_prompt,
                    host != "" ? "ssh://" + host : "",
                    host,
                    null,
                    null,
                    key_type,
                    fp,
                    changed
                );
            }

            return new CredentialPromptInfo (CredentialPromptKind.GENERIC, raw_prompt);
        }

        public static bool validate_host_key_answer (string answer) {
            return answer == "yes" || answer == "no";
        }

        public static string? resolve_askpass_binary () {
            unowned string? env_bin = GLib.Environment.get_variable ("NOGIT_ASKPASS_BIN");
            if (env_bin != null && env_bin != "" && GLib.FileUtils.test (env_bin, GLib.FileTest.IS_EXECUTABLE)) {
                return env_bin;
            }
            string installed = GLib.Path.build_filename (InstallPaths.helper_dir (), InstallPaths.ASKPASS_NAME);
            if (GLib.FileUtils.test (installed, GLib.FileTest.IS_EXECUTABLE)) {
                return installed;
            }
            return null;
        }

        private static string extract_single_quoted_after (string text, string marker) {
            string lower = text.ascii_down ();
            int idx = lower.index_of (marker.ascii_down ());
            if (idx < 0) {
                return "";
            }
            int start = idx + marker.length;
            int end = text.index_of_char ('\'', start);
            if (end <= start) {
                return "";
            }
            return text.substring (start, end - start);
        }

        private static void parse_url_parts (string url, out string host, out string? user) {
            host = "";
            user = null;
            if (url == "") {
                return;
            }
            string rest = url;
            int scheme_sep = rest.index_of ("://");
            if (scheme_sep >= 0) {
                rest = rest.substring (scheme_sep + 3);
            }
            int slash = rest.index_of_char ('/');
            string authority = (slash >= 0) ? rest.substring (0, slash) : rest;
            int at = authority.last_index_of_char ('@');
            if (at >= 0) {
                string u = authority.substring (0, at);
                if (u != "") {
                    user = GLib.Uri.unescape_string (u) ?? u;
                }
                host = authority.substring (at + 1);
            } else {
                host = authority;
            }
        }
    }
}
