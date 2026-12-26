using NoGit.Core;

namespace NoGit.ViewModels {

    /**
     * Presentation helpers shared by row view models (no GTK). Kept here, not in core, because
     * they produce display text, not data.
     */
    public class Format : GLib.Object {

        /**
         * "Today 14:22", "Yesterday 09:05", "3d ago" (2–6 days), "12 Nov" (this year),
         * "12 Nov 2024" (older). Future times (clock skew) show as "Today hh:mm" / the date.
         */
        /**
         * Clock used when relative_date () is called without `now`. Demo mode sets it to the
         * sample data's reference time so demo screens (and their screenshots) do not change
         * from day to day; null (the default) means the real clock.
         */
        public static GLib.DateTime? fixed_now = null;

        private const string[] MONTHS = { N_("Jan"), N_("Feb"), N_("Mar"), N_("Apr"), N_("May"), N_("Jun"),
                                           N_("Jul"), N_("Aug"), N_("Sep"), N_("Oct"), N_("Nov"), N_("Dec") };

        public static string relative_date (GLib.DateTime when, GLib.DateTime? now = null) {
            // Shown in local time, or in the fixed clock's time zone (demo: stable on every machine).
            var reference = now ?? fixed_now;
            var zone = (now == null && fixed_now != null) ? fixed_now.get_timezone () : new GLib.TimeZone.local ();
            var n = (reference ?? new GLib.DateTime.now (zone)).to_timezone (zone);
            var w = when.to_timezone (zone);
            int day_diff = days_between (w, n, zone);
            if (day_diff <= 0) {
                return _("Today %s").printf (w.format ("%H:%M"));
            }
            if (day_diff == 1) {
                return _("Yesterday %s").printf (w.format ("%H:%M"));
            }
            if (day_diff < 7) {
                return ngettext ("%dd ago", "%dd ago", (ulong) day_diff).printf (day_diff);
            }
            string day_month = _("%d %s").printf (w.get_day_of_month (), _(MONTHS[w.get_month () - 1]));
            if (w.get_year () == n.get_year ()) {
                return day_month;
            }
            return _("%s %d").printf (day_month, w.get_year ());
        }

        /** "2026-02-02 10:22", in the same time zone as relative_date (). */
        public static string full_date (GLib.DateTime when) {
            var zone = fixed_now != null ? fixed_now.get_timezone () : new GLib.TimeZone.local ();
            return when.to_timezone (zone).format ("%Y-%m-%d %H:%M") ?? "";
        }

        private static int days_between (GLib.DateTime earlier, GLib.DateTime later, GLib.TimeZone zone) {
            var a = new GLib.DateTime (zone, earlier.get_year (), earlier.get_month (), earlier.get_day_of_month (), 0, 0, 0);
            var b = new GLib.DateTime (zone, later.get_year (), later.get_month (), later.get_day_of_month (), 0, 0, 0);
            return (int) (b.difference (a) / GLib.TimeSpan.DAY);
        }

        /** "Maya Singh" → "MS", "maya" → "M", "" → "?". */
        public static string initials (string name) {
            var sb = new GLib.StringBuilder ();
            foreach (unowned string part in name.strip ().split (" ")) {
                if (part.length == 0) {
                    continue;
                }
                unichar c = part.get_char (0);
                if (c.isalnum ()) {
                    sb.append_unichar (c.toupper ());
                }
                if (sb.str.char_count () == 2) {
                    break;
                }
            }
            return sb.len > 0 ? sb.str : "?";
        }

        /** "+3", "-1", "+3-1", or "" when both are zero. */
        public static string ahead_behind (int ahead, int behind) {
            if (ahead > 0 && behind > 0) {
                return "+%d-%d".printf (ahead, behind);
            }
            if (ahead > 0) {
                return "+%d".printf (ahead);
            }
            if (behind > 0) {
                return "-%d".printf (behind);
            }
            return "";
        }

        /**
         * State name understood by the UI's file icons and CSS (`Widgets.state_icon_name` /
         * `state_css_class`): modified, added, removed, untracked, conflict, renamed.
         */
        public static string file_state (FileStatus status) {
            switch (status) {
                case FileStatus.ADDED:
                case FileStatus.COPIED:
                    return "added";
                case FileStatus.DELETED:
                    return "removed";
                case FileStatus.UNTRACKED:
                    return "untracked";
                case FileStatus.UNMERGED:
                    return "conflict";
                case FileStatus.RENAMED:
                    return "renamed";
                default:
                    return "modified";
            }
        }

        /** Path with the home directory shortened to "~". */
        public static string display_path (string path) {
            string home = GLib.Environment.get_home_dir ();
#if WINDOWS
            // Either separator and any case: git reports C:/Users/me, GLib C:\Users\me.
            string norm = PathUtil.normalize_windows_path (path);
            string norm_home = PathUtil.normalize_windows_path (home);
            if (PathUtil.same_path (norm, norm_home)) {
                return "~";
            }
            if (PathUtil.is_strictly_inside (norm_home, norm)) {
                return "~" + norm.substring (norm_home.length);
            }
            return path;
#else
            if (path == home) {
                return "~";
            }
            if (path.has_prefix (home + "/")) {
                return "~" + path.substring (home.length);
            }
            return path;
#endif
        }

    }
}
