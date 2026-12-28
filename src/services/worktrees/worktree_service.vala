using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    /**
     * One worktree of a repository as every NoGit surface shows it: git's facts plus its color,
     * whether it is the window's own, an agent's, missing, and its change and ahead/behind
     * counts. The counts of other worktrees arrive later (−1 until loaded).
     */
    public class WorktreeSummary : GLib.Object {
        public WorktreeInfo info { get; construct; }
        public string color { get; construct; }
        public bool is_current { get; construct; }
        public bool is_agent { get; construct; }
        public int dirty_count { get; set; default = -1; }
        public int ahead { get; set; default = 0; }
        public int behind { get; set; default = 0; }

        public bool is_main { get { return info.is_main; } }
        /** git reports the folder as gone (`prunable`). */
        public bool is_missing { get { return info.is_prunable; } }
        public bool is_locked { get { return info.is_locked; } }
        public string path { owned get { return info.path.get_path () ?? ""; } }
        public string admin_id { get { return info.admin_id; } }
        /** The folder name, e.g. "smartgit-login". */
        public string display_name { owned get { return GLib.Path.get_basename (path); } }
        /** The branch, or the short commit id when detached. */
        public string branch_label {
            owned get {
                if (info.branch != null && info.branch != "") {
                    return info.branch;
                }
                return info.head != null ? ((Oid) info.head).short_hex () : "";
            }
        }

        public WorktreeSummary (WorktreeInfo info, string color, bool is_current, bool is_agent) {
            Object (info: info, color: color, is_current: is_current, is_agent: is_agent);
        }
    }

    /**
     * The worktrees of one {@link RepositorySession}, with colors and status, shared by every
     * panel, menu and title of the windows showing that repository, so they never disagree and
     * only one place runs `git worktree list`. Starts working on the first {@link start}.
     */
    public class WorktreeService : GLib.Object {
        public const string DEFAULT_NAME_PATTERN = "{repo}-{branch}";
        public const string COPY_FILES_KEY = "nogit.worktree.copyFiles";
        /** The repository's color for new worktrees; unset = the first unused palette color. */
        public const string DEFAULT_COLOR_KEY = "nogit.worktree.defaultColor";

        private weak RepositorySession session;
        private GLib.Cancellable? refresh_cancel = null;
        private uint idle_id = 0;
        private bool started = false;
        private bool shut_down = false;
        private ulong cache_sig = 0;
        private RepositorySummaryCache? _summary_cache = null;

        /** WorktreeSummary items: the main worktree first, then git's order. */
        public GLib.ListStore summaries { get; private set; }
        /** True once the list has loaded at least once. */
        public bool loaded { get; private set; default = false; }

        /** Loads the change counts of the other worktrees; null leaves them at −1. */
        public RepositorySummaryCache? summary_cache {
            get { return _summary_cache; }
            set {
                if (_summary_cache != null && cache_sig != 0) {
                    _summary_cache.disconnect (cache_sig);
                    cache_sig = 0;
                }
                _summary_cache = value;
                if (_summary_cache != null) {
                    cache_sig = _summary_cache.summary_updated.connect (on_cached_summary);
                }
            }
        }
        /*
         * Weak references that clear themselves: a refresh still running when the app's services
         * are gone must not reach them.
         */
        private GLib.WeakRef agents_ref = GLib.WeakRef (null);
        private GLib.WeakRef settings_ref = GLib.WeakRef (null);

        /** Tells agent worktrees apart (its worktree root); null falls back to the default `/nogit/worktrees/` folder. */
        public AgentService? agents {
            owned get { return agents_ref.get () as AgentService; }
            set { agents_ref.set (value); }
        }
        /** Where new worktrees go: null = next to the repository; else `<root>/<repo>/<branch>`. */
        public string? location_root { get; set; default = null; }
        /** Folder name next to the repository; `{repo}` and `{branch}` are replaced. */
        public string name_pattern { get; set; default = DEFAULT_NAME_PATTERN; }
        /** When set, its worktree location and name pattern override the two above. */
        public SettingsService? settings {
            owned get { return settings_ref.get () as SettingsService; }
            set { settings_ref.set (value); }
        }

        /** The list or a status count changed. */
        public signal void changed ();

        public WorktreeService (RepositorySession session) {
            this.session = session;
        }

        construct {
            summaries = new GLib.ListStore (typeof (WorktreeSummary));
        }

        /** Starts following the repository (idempotent): loads now, then after ref, HEAD and config changes. */
        public void start () {
            if (started || shut_down || session == null) {
                return;
            }
            started = true;
            session.refreshed.connect (on_session_refreshed);
            session.status_changed.connect (on_status_changed);
            schedule_refresh ();
        }

        public void shutdown () {
            shut_down = true;
            if (idle_id != 0) {
                GLib.Source.remove (idle_id);
                idle_id = 0;
            }
            if (refresh_cancel != null) {
                refresh_cancel.cancel ();
            }
            summary_cache = null;
            if (started && session != null) {
                session.refreshed.disconnect (on_session_refreshed);
                session.status_changed.disconnect (on_status_changed);
            }
        }

        private void on_session_refreshed (RefreshScope scope) {
            if ((scope & (RefreshScope.REFS | RefreshScope.HEAD | RefreshScope.CONFIG)) != 0) {
                schedule_refresh ();
            }
        }

        private void on_status_changed (StatusSnapshot status) {
            var cur = current;
            if (cur != null && apply_status (cur, status)) {
                changed ();
            }
        }

        public void schedule_refresh () {
            if (idle_id != 0 || shut_down) {
                return;
            }
            idle_id = GLib.Idle.add_full (GLib.Priority.DEFAULT_IDLE + 24, () => {
                idle_id = 0;
                refresh.begin ();
                return GLib.Source.REMOVE;
            });
        }

        /** Reloads the list now. Errors (bare or damaged repositories) leave the old list. */
        public async void refresh () {
            if (shut_down || session == null) {
                return;
            }
            if (refresh_cancel != null) {
                refresh_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            refresh_cancel = cancel;
            var s = session;
            try {
                var list = yield s.backend.worktrees (s.info, cancel);
                ConfigSnapshot? cfg = s.config;
                if (cfg == null) {
                    cfg = yield s.backend.config (s.info, cancel);
                }
                if (cancel.is_cancelled () || shut_down) {
                    return;
                }
                var items = build (list, cfg);
                summaries.splice (0, summaries.get_n_items (), items.to_array ());
                loaded = true;
                load_other_statuses (items);
                changed ();
            } catch (GLib.IOError.CANCELLED e) {
                // superseded
            } catch (GLib.Error e) {
                GLib.debug ("worktree list skipped: %s", e.message);
            }
        }

        private Gee.ArrayList<WorktreeSummary> build (Gee.List<WorktreeInfo> list, ConfigSnapshot? cfg) {
            var ag = agents;
            string? agent_root = ag != null ? ag.effective_worktree_root () : null;
            var items = summarize (list, cfg, session_root (), agent_root, _summary_cache);
            foreach (var item in items) {
                if (item.is_current && session.status != null) {
                    apply_status (item, session.status);
                }
            }
            return items;
        }

        /**
         * The summaries for git's worktree list `list`: colors from `cfg` (stored ones first, the
         * others get the first unused palette color, in admin-name order), the current flag for
         * `current_root`, the agent flag for worktrees under `agent_root`, and the counts of
         * other worktrees from `cache` where it has them. Also used for closed repositories.
         */
        public static Gee.ArrayList<WorktreeSummary> summarize (
            Gee.List<WorktreeInfo> list,
            ConfigSnapshot? cfg,
            string? current_root,
            string? agent_root,
            RepositorySummaryCache? cache
        ) {
            string cur_canon = current_root != null && current_root != "" ? canonical (current_root) : "";
            string agent_canon = agent_root != null ? canonical (agent_root) : "";

            var colors = new Gee.HashMap<string, string> ();
            var used = new Gee.HashSet<string> ();
            var unset = new Gee.ArrayList<WorktreeInfo> ();
            foreach (var wt in list) {
                string key = wt.is_main ? "" : wt.admin_id;
                string? stored = WorktreeColors.stored (cfg, key);
                if (stored == null && wt.is_main) {
                    stored = WorktreeColors.MAIN_COLOR;
                }
                if (stored != null) {
                    colors.set (wt.path.get_path () ?? "", stored);
                    used.add (stored);
                } else {
                    unset.add (wt);
                }
            }
            unset.sort ((a, b) => GLib.strcmp (a.admin_id != "" ? a.admin_id : (a.path.get_path () ?? ""),
                                               b.admin_id != "" ? b.admin_id : (b.path.get_path () ?? "")));
            int idx = 0;
            foreach (var wt in unset) {
                string c = WorktreeColors.first_unused (used, idx++);
                used.add (c);
                colors.set (wt.path.get_path () ?? "", c);
            }

            var items = new Gee.ArrayList<WorktreeSummary> ();
            foreach (var wt in list) {
                string p = wt.path.get_path () ?? "";
                string canon = canonical (p);
                bool is_cur = cur_canon != "" && canon == cur_canon;
                bool is_agent = !wt.is_main && is_agent_path (p, canon, agent_canon);
                var item = new WorktreeSummary (wt, colors.get (p) ?? WorktreeColors.MAIN_COLOR, is_cur, is_agent);
                if (!is_cur && cache != null) {
                    var cached = cache.peek (p);
                    if (cached != null && cached.loaded && !cached.has_error) {
                        apply_cached (item, cached);
                    }
                }
                items.add (item);
            }
            return items;
        }

        private static bool is_agent_path (string p, string canon, string agent_canon) {
            if (agent_canon != "") {
                return canon.has_prefix (agent_canon + "/") || canon.has_prefix (agent_canon + "\\");
            }
            return ("/nogit/worktrees/" in p) || ("\\nogit\\worktrees\\" in p);
        }

        private void load_other_statuses (Gee.List<WorktreeSummary> items) {
            if (_summary_cache == null) {
                return;
            }
            var paths = new Gee.ArrayList<string> ();
            foreach (var it in items) {
                if (!it.is_current && !it.is_missing && !it.info.is_bare && it.path != "") {
                    paths.add (it.path);
                }
            }
            if (paths.size > 0) {
                _summary_cache.refresh_paths (paths);
            }
        }

        private void on_cached_summary (string canon) {
            if (shut_down || _summary_cache == null) {
                return;
            }
            for (uint i = 0; i < summaries.get_n_items (); i++) {
                var it = (WorktreeSummary) summaries.get_item (i);
                if (!it.is_current && canonical (it.path) == canon) {
                    var cached = _summary_cache.peek (canon);
                    if (cached != null && !cached.has_error) {
                        apply_cached (it, cached);
                        changed ();
                    }
                    return;
                }
            }
        }

        private static void apply_cached (WorktreeSummary item, RepositorySummaryInfo cached) {
            item.dirty_count = cached.change_count;
            item.ahead = cached.ahead;
            item.behind = cached.behind;
        }

        /* Returns true when a count changed. */
        private static bool apply_status (WorktreeSummary item, StatusSnapshot status) {
            int changes = 0;
            foreach (var e in status.entries) {
                if (e.worktree_status != FileStatus.IGNORED) {
                    changes++;
                }
            }
            int ahead = status.branch != null ? status.branch.ahead : 0;
            int behind = status.branch != null ? status.branch.behind : 0;
            if (item.dirty_count == changes && item.ahead == ahead && item.behind == behind) {
                return false;
            }
            item.dirty_count = changes;
            item.ahead = ahead;
            item.behind = behind;
            return true;
        }

        /* ---- lookups ---- */

        /** The worktree this session shows, once loaded. */
        public WorktreeSummary? current {
            owned get {
                for (uint i = 0; i < summaries.get_n_items (); i++) {
                    var it = (WorktreeSummary) summaries.get_item (i);
                    if (it.is_current) {
                        return it;
                    }
                }
                return null;
            }
        }

        public WorktreeSummary? main_worktree {
            owned get {
                for (uint i = 0; i < summaries.get_n_items (); i++) {
                    var it = (WorktreeSummary) summaries.get_item (i);
                    if (it.is_main) {
                        return it;
                    }
                }
                return null;
            }
        }

        /** The worktree with `branch` (a local branch name, no `refs/heads/`) checked out, or null. */
        public WorktreeSummary? find_by_branch (string branch) {
            for (uint i = 0; i < summaries.get_n_items (); i++) {
                var it = (WorktreeSummary) summaries.get_item (i);
                if (it.info.branch == branch) {
                    return it;
                }
            }
            return null;
        }

        public WorktreeSummary? find_by_path (string path) {
            string canon = canonical (path);
            for (uint i = 0; i < summaries.get_n_items (); i++) {
                var it = (WorktreeSummary) summaries.get_item (i);
                if (canonical (it.path) == canon) {
                    return it;
                }
            }
            return null;
        }

        /** The `nogit.worktree.copyFiles` patterns of this repository (D3), possibly empty. */
        public Gee.List<string> copy_patterns () {
            var cfg = session != null ? session.config : null;
            if (cfg == null) {
                return new Gee.ArrayList<string> ().read_only_view;
            }
            return cfg.get_all (COPY_FILES_KEY);
        }

        /**
         * The color for a new worktree: the repository's default color (`nogit.worktree.defaultColor`)
         * when set, else a palette color no worktree uses yet.
         */
        public string next_color () {
            var cfg = session != null ? session.config : null;
            string? preset = cfg != null ? cfg.get_string (DEFAULT_COLOR_KEY) : null;
            if (preset != null && WorktreeColors.is_valid (preset.strip ())) {
                return preset.strip ();
            }
            var used = new Gee.HashSet<string> ();
            for (uint i = 0; i < summaries.get_n_items (); i++) {
                used.add (((WorktreeSummary) summaries.get_item (i)).color);
            }
            return WorktreeColors.first_unused (used, (int) summaries.get_n_items ());
        }

        /** Stores `color` for `item` in the repository's git config; the list reloads after. */
        public async OpOutcome? set_color (WorktreeSummary item, string color) {
            if (session == null || session.operations == null || !WorktreeColors.is_valid (color)) {
                return null;
            }
            return yield session.operations.set_config (WorktreeColors.config_key (item.is_main ? "" : item.admin_id), color);
        }

        /* ---- folder suggestions (D2) ---- */

        /** A free folder for a new worktree named after `label` (usually the branch). */
        public GLib.File suggest_path (string label) {
            var main = main_worktree;
            string main_root = main != null ? main.path : session_root ();
            var taken = new Gee.HashSet<string> ();
            for (uint i = 0; i < summaries.get_n_items (); i++) {
                taken.add (canonical (((WorktreeSummary) summaries.get_item (i)).path));
            }
            var st = settings;
            if (st != null) {
                return suggest_path_for (main_root, label, st.effective_worktree_root (),
                                         st.worktree_name_pattern, taken);
            }
            return suggest_path_for (main_root, label, location_root, name_pattern, taken);
        }

        /**
         * The folder rules on their own, for tests: next to `main_root` as `name_pattern`
         * (`{repo}-{branch}`), or `<location_root>/<repo>/<branch>`; `-2`, `-3`… is added while the
         * folder exists on disk or is in `taken` (canonical paths).
         */
        public static GLib.File suggest_path_for (
            string main_root,
            string label,
            string? location_root,
            string name_pattern,
            Gee.Set<string> taken
        ) {
            string repo = GLib.Path.get_basename (main_root);
            string slug = slug_for (label);
            if (slug == "") {
                slug = "worktree";
            }
            string base_path;
            if (location_root != null && location_root.strip () != "") {
                base_path = GLib.Path.build_filename (location_root.strip (), repo, slug);
            } else {
                string pattern = name_pattern.strip () != "" ? name_pattern.strip () : DEFAULT_NAME_PATTERN;
                string name = slug_for (pattern.replace ("{repo}", repo).replace ("{branch}", slug));
                base_path = GLib.Path.build_filename (GLib.Path.get_dirname (main_root), name != "" ? name : slug);
            }
            string candidate = base_path;
            int n = 2;
            while (GLib.FileUtils.test (candidate, GLib.FileTest.EXISTS) || taken.contains (canonical (candidate))) {
                candidate = "%s-%d".printf (base_path, n++);
            }
            return GLib.File.new_for_path (candidate);
        }

        /** A folder-safe form of `label`: `/`, spaces and other unsafe characters become `-`. */
        public static string slug_for (string label) {
            var sb = new StringBuilder ();
            bool dash = false;
            for (int i = 0; i < label.length; i++) {
                char ch = label[i];
                bool keep = ch.isalnum () || ch == '.' || ch == '_' || ch == '-' || (uchar) ch >= 0x80;
                if (keep && ch != '-') {
                    sb.append_c (ch);
                    dash = false;
                } else if (!dash && sb.len > 0) {
                    sb.append_c ('-');
                    dash = true;
                }
            }
            string s = sb.str;
            while (s.has_suffix ("-") || s.has_suffix (".")) {
                s = s.substring (0, s.length - 1);
            }
            while (s.has_prefix (".")) {
                s = s.substring (1);
            }
            return s;
        }

        private string session_root () {
            if (session == null) {
                return "";
            }
            return (session.info.work_tree ?? session.info.git_dir).get_path () ?? "";
        }

        private static string canonical (string p) {
            return p != "" ? PathUtil.canonical_path (p) : "";
        }
    }
}
