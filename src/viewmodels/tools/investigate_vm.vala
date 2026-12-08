using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum InvestigatePerspective {
        BLAME,
        BLAME_ORIGINS,
        ORIGINS,
        DIFF,
        LOG;

        public string label () {
            switch (this) {
                case BLAME:         return _("Blame");
                case BLAME_ORIGINS: return _("Blame+Origins");
                case ORIGINS:       return _("Origins");
                case DIFF:          return _("Diff");
                case LOG:           return _("Log");
            }
            return _("Blame+Origins");
        }
    }

    public class InvestigateFrame : GLib.Object {
        public string path { get; construct; }
        public Oid? commit_oid { get; private set; }
        public int start_line { get; set; }
        public int end_line { get; set; }
        public InvestigateBlameData? blame_data { get; set; default = null; }
        public Gee.ArrayList<InvestigateHit> hits { get; private set; default = new Gee.ArrayList<InvestigateHit> (); }
        public int selected_hit_index { get; set; default = -1; }

        public string revision_label {
            owned get {
                return commit_oid != null ? commit_oid.short_hex (8) : _("Worktree");
            }
        }

        public InvestigateFrame (string path, Oid? commit_oid, int start_line, int end_line) {
            Object (path: path);
            this.commit_oid = commit_oid;
            this.start_line = start_line;
            this.end_line = end_line;
        }
    }

    public class InvestigateViewModel : RepositoryViewModel {
        public const int MAX_CANDIDATES = 50;

        public FileTarget? target { get; construct; }
        public SettingsService? settings { get; construct; }
        public InvestigateService service { get; private set; }
        public GLib.ListStore hits { get; private set; }

        public InvestigatePerspective perspective { get; set; default = InvestigatePerspective.BLAME_ORIGINS; }
        public bool follow_renames { get; set; default = true; }
        public bool ignore_whitespace { get; set; default = false; }

        public string path { get; private set; default = ""; }
        public Oid? current_commit { get; private set; default = null; }
        public string revision_label { get; private set; default = ""; }
        public int selected_start_line { get; private set; default = 1; }
        public int selected_end_line { get; private set; default = 1; }
        public string selection_badge_text { get; private set; default = ""; }
        public string window_title { get; private set; default = ""; }
        public string blame_title { get; private set; default = ""; }
        public string breadcrumb_text { get; private set; default = ""; }
        public string summary_badge_text { get; private set; default = ""; }
        public string matches_count_text { get; private set; default = ""; }
        public string diff_text { get; private set; default = ""; }
        public string diff_subtitle { get; private set; default = ""; }
        public string diff_sim_badge { get; private set; default = ""; }
        public string status_text { get; private set; default = ""; }
        public string status_detail_text { get; private set; default = ""; }

        public string status_origin_text { get; private set; default = ""; }
        public int selected_hit_index { get; set; default = -1; }
        public InvestigateHit? selected_hit { get; private set; default = null; }
        public bool loading { get; private set; default = false; }
        public bool can_go_deeper { get; private set; default = false; }
        public bool can_go_back { get; private set; default = false; }

        public InvestigateBlameData? current_blame { get; private set; default = null; }
        public Gee.ArrayList<Commit> nav_commits { get; private set; default = new Gee.ArrayList<Commit> (); }

        private Gee.ArrayList<InvestigateFrame> frames = new Gee.ArrayList<InvestigateFrame> ();
        private GLib.Cancellable? load_cancel = null;
        private GLib.Cancellable? search_cancel = null;
        private GLib.Cancellable? diff_cancel = null;
        private uint search_seq = 0;
        private bool initializing = true;

        public signal void blame_changed ();
        public signal void nav_changed ();

        public InvestigateViewModel (
            RepositorySession session,
            SettingsService? settings = null,
            FileTarget? target = null
        ) {
            Object (
                session: session,
                settings: settings,
                target: target
            );
        }

        construct {
            revision_label = _("Worktree");
            selection_badge_text = _("No lines selected");
            window_title = _("Investigate");
            blame_title = _("Blame");
            summary_badge_text = _("0 candidates");
            matches_count_text = _("0 matches");
            status_text = _("Ready");
            status_detail_text = _("Investigate · Follow Renames: On");
            hits = new GLib.ListStore (typeof (InvestigateHit));
            service = new InvestigateService (session, settings);

            if (settings != null) {
                follow_renames = settings.investigate_follow_renames;
                ignore_whitespace = settings.investigate_ignore_ws;
                settings.bind_property (
                    "investigate-follow-renames",
                    this,
                    "follow-renames",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
                settings.bind_property (
                    "investigate-ignore-ws",
                    this,
                    "ignore-whitespace",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }

            initializing = false;

            notify["perspective"].connect (update_titles_and_status);
            notify["follow-renames"].connect (() => {
                update_titles_and_status ();
                if (!initializing && frames.size > 0) {
                    reload_current_frame.begin ();
                }
            });
            notify["ignore-whitespace"].connect (() => {
                if (!initializing && frames.size > 0) {
                    investigate_current_range.begin ();
                }
            });
            notify["selected-hit-index"].connect (() => {
                on_selected_hit_changed ();
            });

            if (target != null && target.path.strip () != "") {
                open_target (target);
            } else {
                update_titles_and_status ();
            }
        }

        public override void dispose_vm () {
            cancel_active ();
            base.dispose_vm ();
        }

        public void cancel_active () {
            if (load_cancel != null) {
                load_cancel.cancel ();
                load_cancel = null;
            }
            if (search_cancel != null) {
                search_cancel.cancel ();
                search_cancel = null;
            }
            if (diff_cancel != null) {
                diff_cancel.cancel ();
                diff_cancel = null;
            }
        }

        public int frame_count () {
            return frames.size;
        }

        public string frame_path (int idx) {
            return (idx >= 0 && idx < frames.size) ? frames.get (idx).path : "";
        }

        public void open_target (FileTarget new_target) {
            cancel_active ();
            frames.clear ();
            int s = new_target.start_line > 0 ? new_target.start_line : 1;
            int e = new_target.end_line >= s ? new_target.end_line : s;
            frames.add (new InvestigateFrame (new_target.path, new_target.commit, s, e));
            apply_top_frame_header ();
            reload_current_frame.begin ();
        }

        public void select_lines (int start_line, int end_line) {
            if (frames.size == 0) {
                return;
            }
            var top = frames.get (frames.size - 1);
            int max_l = (current_blame != null && current_blame.lines.length > 0)
                ? current_blame.lines.length
                : int.max (1, int.max (start_line, end_line));
            int s = start_line.clamp (1, max_l);
            int e = end_line.clamp (s, max_l);
            if (top.start_line == s && top.end_line == e && top.blame_data != null && hits.get_n_items () > 0) {
                return;
            }
            top.start_line = s;
            top.end_line = e;
            selected_start_line = s;
            selected_end_line = e;
            update_titles_and_status ();
            investigate_current_range.begin ();
        }

        public void select_hit (int index) {
            if (index == selected_hit_index) {
                return;
            }
            if (index < 0 || index >= (int) hits.get_n_items ()) {
                selected_hit_index = -1;
            } else {
                selected_hit_index = index;
            }
        }

        public void go_deeper () {
            if (frames.size == 0) {
                return;
            }
            InvestigateHit? hit = selected_hit;
            if (hit != null) {
                // Step into the chosen origin hit as a new navigation frame.
                cancel_active ();
                var next = new InvestigateFrame (hit.path, hit.commit.oid, hit.start_line, hit.end_line);
                frames.add (next);
                apply_top_frame_header ();
                reload_current_frame.begin ();
                return;
            }

            // Fallback when no candidate is highlighted: follow selected line's blame commit parent.
            if (current_blame != null && current_blame.blame != null) {
                var hunk = hunk_for_line (current_blame.blame, selected_start_line);
                if (hunk != null && !hunk.commit.boundary) {
                    Oid? target_oid = hunk.commit.previous_oid ?? hunk.commit.oid;
                    string next_path = hunk.commit.previous_path ?? hunk.orig_path;
                    int next_line = hunk.orig_line + (selected_start_line - hunk.final_line);
                    if (next_line < 1) {
                        next_line = 1;
                    }
                    cancel_active ();
                    frames.add (new InvestigateFrame (next_path, target_oid, next_line, next_line));
                    apply_top_frame_header ();
                    reload_current_frame.begin ();
                }
            }
        }

        public static BlameHunk? hunk_for_line (BlameResult blame, int line_1based) {
            foreach (var h in blame.hunks) {
                if (line_1based >= h.final_line && line_1based < h.final_line + h.line_count) {
                    return h;
                }
            }
            return null;
        }

        public void go_back () {
            if (frames.size <= 1) {
                return;
            }
            cancel_active ();
            frames.remove_at (frames.size - 1);
            var top = frames.get (frames.size - 1);
            apply_top_frame_header ();
            current_blame = top.blame_data;
            blame_changed ();
            if (top.blame_data == null) {
                reload_current_frame.begin ();
            } else {
                populate_hits (top.hits);
                update_nav_commits ();
                update_titles_and_status ();
            }
        }

        public void jump_to_frame (int index) {
            if (index < 0 || index >= frames.size - 1) {
                return;
            }
            cancel_active ();
            while (frames.size - 1 > index) {
                frames.remove_at (frames.size - 1);
            }
            var top = frames.get (frames.size - 1);
            apply_top_frame_header ();
            current_blame = top.blame_data;
            blame_changed ();
            if (top.blame_data == null) {
                reload_current_frame.begin ();
            } else {
                populate_hits (top.hits);
                update_nav_commits ();
                update_titles_and_status ();
            }
        }

        private void apply_top_frame_header () {
            if (frames.size == 0) {
                path = "";
                current_commit = null;
                revision_label = _("Worktree");
                can_go_back = false;
                update_titles_and_status ();
                return;
            }
            var top = frames.get (frames.size - 1);
            path = top.path;
            current_commit = top.commit_oid;
            revision_label = top.revision_label;
            selected_start_line = top.start_line;
            selected_end_line = top.end_line;
            can_go_back = frames.size > 1;
            update_titles_and_status ();
        }

        private async void reload_current_frame () {
            if (frames.size == 0) {
                return;
            }
            var top = frames.get (frames.size - 1);
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            loading = true;
            status_text = _("Loading blame…");
            update_titles_and_status ();

            try {
                var data = yield service.load_file_blame (
                    top.path, top.commit_oid, follow_renames, ignore_whitespace, cancel
                );
                if (cancel.is_cancelled () || load_cancel != cancel) {
                    return;
                }
                top.blame_data = data;
                if (data.lines.length > 0) {
                    top.start_line = top.start_line.clamp (1, data.lines.length);
                    top.end_line = top.end_line.clamp (top.start_line, data.lines.length);
                }
                selected_start_line = top.start_line;
                selected_end_line = top.end_line;
                current_blame = data;
                blame_changed ();
                yield investigate_current_range ();
            } catch (GLib.Error e) {
                if (e is GLib.IOError.CANCELLED) {
                    status_text = _("Cancelled");
                } else {
                    status_text = _("Failed: %s").printf (e.message);
                }
                loading = false;
            } finally {
                if (load_cancel == cancel) {
                    load_cancel = null;
                }
            }
        }

        private async void investigate_current_range () {
            if (frames.size == 0) {
                return;
            }
            var top = frames.get (frames.size - 1);
            if (top.blame_data == null) {
                return;
            }
            if (search_cancel != null) {
                search_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            search_cancel = cancel;
            uint my_seq = ++search_seq;
            loading = true;
            status_text = _("Investigating…");

            try {
                var found = yield service.investigate_range_with_blame (
                    top.path,
                    top.commit_oid,
                    top.blame_data.lines,
                    top.start_line,
                    top.end_line,
                    follow_renames,
                    ignore_whitespace,
                    MAX_CANDIDATES,
                    top.blame_data.blame,
                    cancel
                );
                if (cancel.is_cancelled () || my_seq != search_seq) {
                    return;
                }
                top.hits.clear ();
                top.hits.add_all (found);
                populate_hits (found);
                update_nav_commits ();
                status_text = _("Ready");
            } catch (GLib.Error e) {
                if (e is GLib.IOError.CANCELLED) {
                    status_text = _("Cancelled");
                } else {
                    status_text = _("Error: %s").printf (e.message);
                }
            } finally {
                if (search_cancel == cancel) {
                    search_cancel = null;
                    loading = false;
                }
            }
        }

        private void populate_hits (Gee.List<InvestigateHit> items) {
            selected_hit = null;
            selected_hit_index = -1;
            hits.remove_all ();
            foreach (var item in items) {
                hits.append (item);
            }
            if (items.size > 0) {
                selected_hit_index = 0;
            } else {
                diff_text = "";
                diff_subtitle = _("No origin candidates matched");
                diff_sim_badge = "";
                status_origin_text = "";
            }
            update_titles_and_status ();
        }

        private void on_selected_hit_changed () {
            int n = (int) hits.get_n_items ();
            if (selected_hit_index < 0 || selected_hit_index >= n) {
                selected_hit = null;
                can_go_deeper = false;
                return;
            }
            var hit = hits.get_item (selected_hit_index) as InvestigateHit;
            selected_hit = hit;
            can_go_deeper = (hit != null);
            if (hit != null) {
                int pct = ((int) (hit.similarity * 100.0 + 0.5)).clamp (0, 100);
                diff_subtitle = _("%s (%s) → %s (%s)").printf (
                    GLib.Path.get_basename (hit.path),
                    hit.commit.oid.short_hex (8),
                    GLib.Path.get_basename (path),
                    revision_label
                );
                diff_sim_badge = "%d%% similarity".printf (pct);
                status_origin_text = _("Origin: %s (%s, %d%% match)").printf (
                    hit.commit.oid.short_hex (8),
                    GLib.Path.get_basename (hit.path),
                    pct
                );
                load_diff_for_hit.begin (hit);
            }
        }

        private async void load_diff_for_hit (InvestigateHit hit) {
            if (frames.size == 0 || current_blame == null) {
                return;
            }
            if (diff_cancel != null) {
                diff_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            diff_cancel = cancel;
            try {
                string txt = yield service.build_comparison_diff (
                    hit,
                    path,
                    revision_label,
                    current_blame.lines,
                    selected_start_line,
                    selected_end_line,
                    ignore_whitespace,
                    cancel
                );
                if (!cancel.is_cancelled () && diff_cancel == cancel) {
                    diff_text = txt;
                }
            } catch (GLib.Error e) {
                if (!(e is GLib.IOError.CANCELLED)) {
                    diff_text = _("# Failed to load comparison: %s").printf (e.message);
                }
            } finally {
                if (diff_cancel == cancel) {
                    diff_cancel = null;
                }
            }
        }

        private void update_nav_commits () {
            nav_commits.clear ();
            if (frames.size == 0) {
                nav_changed ();
                return;
            }
            var seen = new Gee.HashSet<string> ();
            var top = frames.get (frames.size - 1);
            foreach (var h in top.hits) {
                if (!seen.contains (h.commit.oid.hex)) {
                    seen.add (h.commit.oid.hex);
                    nav_commits.add (h.commit);
                }
                if (nav_commits.size >= 24) {
                    break;
                }
            }
            nav_changed ();
        }

        private void update_titles_and_status () {
            string name = (path != "") ? GLib.Path.get_basename (path) : _("No File");
            window_title = _("Investigate — %s (%s)").printf (name, perspective.label ());
            blame_title = (path != "") ? _("Blame — %s").printf (path) : _("Blame");

            if (selected_start_line > 0 && selected_end_line >= selected_start_line) {
                if (selected_start_line == selected_end_line) {
                    selection_badge_text = _("Selected block: line %d").printf (selected_start_line);
                } else {
                    selection_badge_text = _("Selected block: lines %d–%d").printf (selected_start_line, selected_end_line);
                }
            } else {
                selection_badge_text = _("No lines selected");
            }

            if (frames.size == 0) {
                breadcrumb_text = "";
            } else {
                var crumbs = new string[frames.size];
                for (int i = 0; i < frames.size; i++) {
                    crumbs[i] = GLib.Path.get_basename (frames.get (i).path);
                }
                breadcrumb_text = string.joinv (" ← ", crumbs);
            }

            int n = (int) hits.get_n_items ();
            int top_pct = 0;
            if (n > 0) {
                var first = hits.get_item (0) as InvestigateHit;
                if (first != null) {
                    top_pct = ((int) (first.similarity * 100.0 + 0.5)).clamp (0, 100);
                }
            }
            summary_badge_text = (n > 0)
                ? ngettext ("%d candidate · %d%% top match", "%d candidates · %d%% top match", (ulong) n).printf (n, top_pct)
                : _("0 candidates");
            matches_count_text = ngettext ("%d match", "%d matches", (ulong) n).printf (n);
            status_detail_text = follow_renames
                ? _("Investigate · Follow Renames: On")
                : _("Investigate · Follow Renames: Off");
        }
    }
}
