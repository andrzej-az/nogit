using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum PromptPresetId {
        COMMIT_MESSAGE,
        EXPLAIN_DIFF,
        AUDIT,
        WRITE_TESTS;

        public string key () {
            switch (this) {
                case COMMIT_MESSAGE: return "commit_message";
                case EXPLAIN_DIFF:   return "explain_diff";
                case AUDIT:          return "audit";
                case WRITE_TESTS:    return "write_tests";
            }
            return "audit";
        }

        public string label () {
            switch (this) {
                case COMMIT_MESSAGE: return _("Generate commit message");
                case EXPLAIN_DIFF:   return _("Explain current diff");
                case AUDIT:          return _("Keyboard shortcut accessibility audit");
                case WRITE_TESTS:    return _("Write boundary tests");
            }
            return _("Prompt preset");
        }
    }

    public class PromptPresetPreview : GLib.Object {
        public PromptPresetId preset { get; construct; }
        public string prompt { get; construct; }
        public int file_count { get; construct; }
        public int bytes_size { get; construct; }
        public bool truncated { get; construct; }
        public Gee.ArrayList<string> file_paths { get; private set; default = new Gee.ArrayList<string> (); }

        public PromptPresetPreview (
            PromptPresetId preset,
            string prompt,
            int file_count,
            int bytes_size,
            bool truncated,
            Gee.List<string>? paths = null
        ) {
            Object (
                preset: preset,
                prompt: prompt,
                file_count: file_count,
                bytes_size: bytes_size,
                truncated: truncated
            );
            if (paths != null) {
                file_paths.add_all (paths);
            }
        }

        public string consent_body () {
            string sz = bytes_size >= 1024
                ? "%.1f KiB".printf (bytes_size / 1024.0)
                : "%d B".printf (bytes_size);
            string extra = truncated ? " (capped at 200 KiB)" : "";
            var sb = new GLib.StringBuilder ();
            sb.append_printf (
                "Send %s for %d file%s (%s%s) to the configured AI provider?",
                preset.label (),
                file_count,
                file_count == 1 ? "" : "s",
                sz,
                extra
            );
            if (file_paths.size > 0) {
                sb.append ("\nFiles: ");
                int show = int.min (file_paths.size, 8);
                for (int i = 0; i < show; i++) {
                    if (i > 0) {
                        sb.append (", ");
                    }
                    sb.append (file_paths[i]);
                }
                if (file_paths.size > show) {
                    sb.append_printf (", +%d more", file_paths.size - show);
                }
            }
            return sb.str;
        }
    }

    /**
     * Builds size-capped, privacy-gated prompt presets for Commit Dialog ("Generate Message")
     * and Agent Composer ("Prompts ▾").
     */
    public class PromptPresets : GLib.Object {
        public const int MAX_DIFF_BYTES = 200 * 1024;

        public static AgentProviderId? active_provider (AgentService agents, SettingsService settings) {
            AgentProviderId pref = AgentProviderId.from_id (settings.ai_default_provider);
            if (agents.is_provider_allowed (pref)) {
                return pref;
            }
            if (agents.is_provider_allowed (AgentProviderId.CLAUDE_CODE)) {
                return AgentProviderId.CLAUDE_CODE;
            }
            if (agents.is_provider_allowed (AgentProviderId.CODEX)) {
                return AgentProviderId.CODEX;
            }
            return null;
        }

        public static string build_diff_text (
            Gee.List<FileDiff> diffs,
            out int file_count,
            out int bytes_size,
            out bool truncated
        ) {
            var sb = new GLib.StringBuilder ();
            file_count = diffs.size;
            truncated = false;
            foreach (var fd in diffs) {
                string path = fd.new_path ?? fd.old_path ?? "(unknown)";
                if (fd.binary) {
                    string line = "%s (binary file)\n".printf (path);
                    if (sb.len + line.length > MAX_DIFF_BYTES) {
                        truncated = true;
                        break;
                    }
                    sb.append (line);
                    continue;
                }
                string hdr = "--- %s\n".printf (path);
                if (sb.len + hdr.length > MAX_DIFF_BYTES) {
                    truncated = true;
                    break;
                }
                sb.append (hdr);
                foreach (var hunk in fd.hunks) {
                    if (sb.len + hunk.header.length + 2 > MAX_DIFF_BYTES) {
                        truncated = true;
                        break;
                    }
                    sb.append (hunk.header);
                    sb.append_c ('\n');
                    foreach (var dl in hunk.lines) {
                        string prefix = " ";
                        if (dl.kind == DiffLineKind.ADDED) {
                            prefix = "+";
                        } else if (dl.kind == DiffLineKind.REMOVED) {
                            prefix = "-";
                        }
                        int need = prefix.length + dl.text.length + 1;
                        if ((int) sb.len + need > MAX_DIFF_BYTES) {
                            truncated = true;
                            break;
                        }
                        sb.append (prefix);
                        sb.append (dl.text);
                        if (!dl.text.has_suffix ("\n")) {
                            sb.append_c ('\n');
                        }
                    }
                    if (truncated) {
                        break;
                    }
                }
                if (truncated) {
                    break;
                }
            }
            bytes_size = (int) sb.len;
            return sb.str;
        }

        public static async PromptPresetPreview build_commit_message_preview (
            RepositorySession repo,
            SettingsService settings,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var spec = new DiffSpec ();
            spec.kind = DiffKind.INDEX_VS_HEAD;
            spec.context_lines = settings.diff_context_lines;
            spec.max_bytes = MAX_DIFF_BYTES;
            var diffs = yield repo.backend.diff (repo.info, spec, c);
            int files;
            int sz;
            bool trunc;
            string body = build_diff_text (diffs, out files, out sz, out trunc);
            if (body.strip () == "") {
                throw new GitError.FAILED ("Stage changes first before generating a commit message.");
            }
            var paths = new Gee.ArrayList<string> ();
            foreach (var fd in diffs) {
                paths.add (fd.new_path ?? fd.old_path ?? "(unknown)");
            }
            string prompt = "Write a concise git commit message (imperative subject <= 72 chars, " +
                "optional short body bullets) describing the following staged changes. Return only the commit message.\n\n" + body;
            return new PromptPresetPreview (PromptPresetId.COMMIT_MESSAGE, prompt, files, prompt.length, trunc, paths);
        }

        public static async PromptPresetPreview build_explain_diff_preview (
            RepositorySession repo,
            SettingsService settings,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var spec = new DiffSpec ();
            spec.kind = DiffKind.WORKTREE_VS_HEAD;
            spec.context_lines = settings.diff_context_lines;
            spec.max_bytes = MAX_DIFF_BYTES;
            var diffs = yield repo.backend.diff (repo.info, spec, c);
            int files;
            int sz;
            bool trunc;
            string body = build_diff_text (diffs, out files, out sz, out trunc);
            var paths = new Gee.ArrayList<string> ();
            foreach (var fd in diffs) {
                paths.add (fd.new_path ?? fd.old_path ?? "(unknown)");
            }
            string prompt = "Explain the intent, risks, and key changes in the following diff concisely:\n\n" + body;
            return new PromptPresetPreview (PromptPresetId.EXPLAIN_DIFF, prompt, files, prompt.length, trunc, paths);
        }

        public static PromptPresetPreview build_worktree_preset (PromptPresetId id) {
            if (id == PromptPresetId.AUDIT) {
                string p = "Audit the repository's UI views and keybindings for keyboard navigation, " +
                    "focus order, and accessibility gaps, and propose concise fixes.";
                return new PromptPresetPreview (id, p, 0, p.length, false);
            }
            string pt = "Review the changed modules and write focused boundary and regression tests.";
            return new PromptPresetPreview (PromptPresetId.WRITE_TESTS, pt, 0, pt.length, false);
        }

        public static bool needs_preset_consent (SettingsService settings, PromptPresetId id) {
            return !settings.is_preset_confirmed (id.key ());
        }

        public static void confirm_preset (SettingsService settings, PromptPresetId id, bool dont_ask_again) {
            if (dont_ask_again) {
                settings.mark_preset_confirmed (id.key ());
            }
        }
    }
}
