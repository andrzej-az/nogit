using NoGit.Core;
using NoGit.Git;

namespace NoGit.ViewModels {

    /**
     * Decision outcome from {@link LargeFileGuard} shared across Changes, Blame, and Compare.
     */
    public class LargeFileDecision : GLib.Object {
        public uint64 size_bytes { get; construct; }
        public bool blocked { get; construct; }
        public bool over_hard_limit { get; construct; }
        public bool can_show_anyway { get; construct; }
        public bool can_open_in_compare { get; construct; }
        public string? notice_text { get; construct; }

        public LargeFileDecision (
            uint64 size_bytes,
            bool blocked,
            bool over_hard_limit,
            bool can_show_anyway,
            bool can_open_in_compare,
            string? notice_text
        ) {
            Object (
                size_bytes: size_bytes,
                blocked: blocked,
                over_hard_limit: over_hard_limit,
                can_show_anyway: can_show_anyway,
                can_open_in_compare: can_open_in_compare,
                notice_text: notice_text
            );
        }
    }

    /**
     * Shared guard for large diffs, files, blame targets, and Compare buffers:
     * enforces the 200 MB inline cap, builds size notices with "Show Anyway" /
     * "Open in Compare" eligibility, and measures target sizes off-thread via {@link GitBackend}.
     */
    public class LargeFileGuard : GLib.Object {
        public const uint64 HARD_LIMIT_BYTES = 200UL * 1024UL * 1024UL;
        public const uint64 COMPARE_LIMIT_BYTES = 512UL * 1024UL * 1024UL;
        public const uint64 IMAGE_PREVIEW_MAX_BYTES = 10UL * 1024UL * 1024UL;
        public const uint64 DEFAULT_SOFT_LIMIT_BYTES = 4UL * 1024UL * 1024UL;

        public static string format_size (uint64 bytes) {
            return ByteSizeFormat.format (bytes);
        }

        public static LargeFileDecision evaluate_diff (
            uint64 size_bytes,
            uint64 soft_limit_bytes,
            bool is_binary,
            bool allow_large,
            bool was_truncated
        ) {
            if (size_bytes > HARD_LIMIT_BYTES) {
                bool can_compare = !is_binary && size_bytes <= COMPARE_LIMIT_BYTES;
                string size_str = format_size (size_bytes);
                string msg = can_compare
                    ? _("This diff is %s (over the 200 MB limit). Open in Compare to inspect it cleanly.").printf (size_str)
                    : _("This diff is %s (over the 200 MB limit and cannot be loaded).").printf (size_str);
                return new LargeFileDecision (size_bytes, true, true, false, can_compare, msg);
            }
            if (!allow_large && (was_truncated || (soft_limit_bytes > 0 && size_bytes > soft_limit_bytes))) {
                uint64 shown_sz = size_bytes > 0 ? size_bytes : soft_limit_bytes;
                string msg = _("This diff is %s. Click \"Show Anyway\" to load the full diff.").printf (
                    format_size (shown_sz)
                );
                return new LargeFileDecision (shown_sz, true, false, true, !is_binary, msg);
            }
            return new LargeFileDecision (size_bytes, false, false, false, false, null);
        }

        public static LargeFileDecision evaluate_file (
            uint64 size_bytes,
            uint64 soft_limit_bytes,
            bool is_binary,
            bool allow_large,
            string? context_noun = null,
            bool allow_compare_action = true
        ) {
            string noun = context_noun ?? _("file");
            if (size_bytes > HARD_LIMIT_BYTES) {
                bool can_compare = allow_compare_action && !is_binary && size_bytes <= COMPARE_LIMIT_BYTES;
                string msg = can_compare
                    ? _("This %s is %s (over the 200 MB limit). Open in Compare instead.").printf (noun, format_size (size_bytes))
                    : _("This %s is %s (over the 200 MB limit and cannot be loaded).").printf (noun, format_size (size_bytes));
                return new LargeFileDecision (size_bytes, true, true, false, can_compare, msg);
            }
            if (!allow_large && soft_limit_bytes > 0 && size_bytes > soft_limit_bytes) {
                string msg = _("This %s is %s. Click \"Show Anyway\" to load it.").printf (
                    noun, format_size (size_bytes)
                );
                return new LargeFileDecision (size_bytes, true, false, true, allow_compare_action && !is_binary, msg);
            }
            return new LargeFileDecision (size_bytes, false, false, false, false, null);
        }

        public static bool is_previewable_image_path (string? path) {
            if (path == null || path == "") {
                return false;
            }
            string low = path.ascii_down ();
            return low.has_suffix (".png")
                || low.has_suffix (".jpg")
                || low.has_suffix (".jpeg")
                || low.has_suffix (".svg");
        }
    }
}
