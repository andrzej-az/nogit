namespace NoGit.Services {
    using NoGit.Core;
    using NoGit.Git;

    /**
     * Operating mode of {@link DirectoryTreeMonitor}.
     */
    public enum WatchMode {
        INOTIFY,
        POLLING
    }

    /**
     * Monitors non-ignored directories of a working tree (plus ignore files),
     * enforcing an inotify watch budget and degrading cleanly to adaptive polling
     * when the budget is exhausted or OS monitor setup fails.
     */
    public class DirectoryTreeMonitor : GLib.Object {
        public const int MAX_WALK_ENTRIES = 2000;
        public const uint ACTIVE_POLL_MS = 5000;
        public const uint INACTIVE_POLL_MS = 60000;
        /** Events are collected this long before one `git check-ignore` call checks them all. */
        public const uint EVENT_BATCH_MS = 50;
        /** Above this many changed paths the ignore check is skipped (a status refresh is cheaper). */
        public const int MAX_FILTER_PATHS = 2000;

        public GLib.File work_tree { get; construct; }
        public GLib.File git_dir { get; construct; }
        public GLib.File common_dir { get; construct; }
        public GitRunner runner { get; construct; }
        public int budget_override { get; construct; }

        public WatchMode mode { get; private set; default = WatchMode.INOTIFY; }
        public int budget { get; private set; }
        public bool active {
            get { return _active; }
            set {
                if (_active != value) {
                    _active = value;
                    if (started && mode == WatchMode.POLLING) {
                        restart_poll_timer ();
                    }
                }
            }
        }
        public uint poll_interval_override_ms { get; set; default = 0; }
        /** In POLLING mode, try to go back to file monitoring every this many poll ticks. */
        public uint recovery_ticks { get; set; default = 12; }

        private bool _active = true;
        private bool started = false;
        private bool stopped = false;
        private bool rebuilding = false;
        private bool pending_rebuild = false;
        private uint poll_timer_id = 0;
        private uint poll_ticks = 0;

        // Event batching: paths and new directories collected until the next flush.
        private Gee.HashSet<string> pending_paths = new Gee.HashSet<string> ();
        private Gee.HashSet<string> pending_new_dirs = new Gee.HashSet<string> ();
        private bool pending_gitignore = false;
        private uint flush_source_id = 0;
        private bool flushing = false;

        private IgnoreFilter ignore_filter;
        private Gee.HashMap<string, GLib.FileMonitor> dir_monitors = new Gee.HashMap<string, GLib.FileMonitor> ();
        private Gee.ArrayList<GLib.FileMonitor> exclude_monitors = new Gee.ArrayList<GLib.FileMonitor> ();
        private GLib.Cancellable loop_cancel = new GLib.Cancellable ();

        public signal void worktree_changed ();
        public signal void status_dir_changed ();
        public signal void mode_changed (WatchMode new_mode);

        public DirectoryTreeMonitor (GLib.File work_tree,
                                     GLib.File git_dir,
                                     GLib.File common_dir,
                                     GitRunner runner,
                                     int budget_override = -1) {
            Object (
                work_tree: work_tree,
                git_dir: git_dir,
                common_dir: common_dir,
                runner: runner,
                budget_override: budget_override
            );
        }

        construct {
            ignore_filter = new IgnoreFilter (runner, work_tree);
            budget = (budget_override >= 0) ? budget_override : compute_default_budget ();
        }

        public static int compute_default_budget () {
            try {
                string contents;
                if (GLib.FileUtils.get_contents ("/proc/sys/fs/inotify/max_user_watches", out contents)) {
                    int64 max_watches;
                    if (int64.try_parse (contents.strip (), out max_watches, null, 10) && max_watches > 0) {
                        int64 quarter = max_watches / 4;
                        return (int) int64.min (30000, int64.max (1, quarter));
                    }
                }
            } catch (GLib.Error e) {
                GLib.debug ("Unable to read max_user_watches: %s", e.message);
            }
            return 8192;
        }

        public int watched_dir_count () {
            return dir_monitors.size;
        }

        public void start () {
            if (started || stopped) {
                return;
            }
            started = true;
            setup_exclude_monitors.begin ();
            rebuild_watches.begin ();
        }

        public void stop () {
            if (stopped) {
                return;
            }
            stopped = true;
            loop_cancel.cancel ();
            cancel_poll_timer ();
            if (flush_source_id != 0) {
                GLib.Source.remove (flush_source_id);
                flush_source_id = 0;
            }
            clear_dir_monitors ();
            foreach (var m in exclude_monitors) {
                m.cancel ();
            }
            exclude_monitors.clear ();
        }

        private async void setup_exclude_monitors () {
            var exclude_file = common_dir.get_child ("info").get_child ("exclude");
            attach_exclude_file_monitor (exclude_file);

            try {
                var opts = new RunOptions ();
                opts.optional_locks = true;
                opts.ok_exit_codes = { 0, 1 };
                var res = yield runner.run (
                    work_tree,
                    { "config", "--path", "--get", "core.excludesFile" },
                    opts,
                    loop_cancel
                );
                if (!stopped && res.exit_status == 0 && res.stdout_bytes != null) {
                    string path = res.stdout_text.strip ();
                    if (path != "") {
                        attach_exclude_file_monitor (GLib.File.new_for_path (path));
                    }
                }
            } catch (GLib.Error e) {
                GLib.debug ("core.excludesFile lookup skipped: %s", e.message);
            }
        }

        private void attach_exclude_file_monitor (GLib.File file) {
            if (stopped) {
                return;
            }
            try {
                var m = file.monitor_file (GLib.FileMonitorFlags.NONE, loop_cancel);
                m.changed.connect ((f, other, ev) => {
                    if (!stopped && is_meaningful_event (ev)) {
                        rebuild_watches.begin ();
                        worktree_changed ();
                    }
                });
                exclude_monitors.add (m);
            } catch (GLib.Error e) {
                GLib.debug ("Exclude monitor attach failed for %s: %s", file.get_path () ?? "", e.message);
            }
        }

        private async void rebuild_watches () {
            if (stopped) {
                return;
            }
            if (rebuilding) {
                pending_rebuild = true;
                return;
            }
            rebuilding = true;

            try {
                var dirs = yield collect_initial_directories ();
                if (stopped) {
                    return;
                }
                if (dirs.size > budget) {
                    if (mode != WatchMode.POLLING) {
                        switch_to_polling ("dir count %d exceeds budget %d".printf (dirs.size, budget));
                    }
                    return;
                }

                // Fits the budget (again): leave POLLING before attaching monitors.
                cancel_poll_timer ();
                update_mode (WatchMode.INOTIFY);
                clear_dir_monitors ();
                foreach (var dir_rel in dirs) {
                    if (!attach_dir_monitor (dir_rel)) {
                        return;
                    }
                }
                update_mode (WatchMode.INOTIFY);
            } finally {
                rebuilding = false;
                if (pending_rebuild && !stopped) {
                    pending_rebuild = false;
                    rebuild_watches.begin ();
                }
            }
        }

        /*
         * Directories to monitor: parents of every tracked or untracked-but-not-ignored file,
         * plus wholly untracked directories (which also covers empty ones). Two ls-files calls:
         * without --directory, so files inside untracked directories are listed individually
         * and their subdirectories get monitors; with --directory, for untracked directory roots.
         * git never lists files inside nested repositories, so parents of listed files need no
         * disk check; only "dir/" entries (which may be nested repositories) are checked.
         */
        private async Gee.HashSet<string> collect_initial_directories () {
            var dirs = new Gee.HashSet<string> ();
            dirs.add ("");

            var opts = new RunOptions ();
            opts.optional_locks = true;
            try {
                var files = yield runner.run (
                    work_tree,
                    { "ls-files", "-z", "--cached", "--others", "--exclude-standard" },
                    opts,
                    loop_cancel
                );
                foreach (var p in PathUtil.split_nul (files.stdout_bytes)) {
                    add_entry (p, dirs);
                }
                var roots = yield runner.run (
                    work_tree,
                    { "ls-files", "-z", "--others", "--exclude-standard", "--directory" },
                    opts,
                    loop_cancel
                );
                foreach (var p in PathUtil.split_nul (roots.stdout_bytes)) {
                    add_entry (p, dirs);
                }
            } catch (GLib.Error e) {
                GLib.debug ("ls-files directory scan failed: %s", e.message);
            }
            return dirs;
        }

        private void add_entry (string raw_rel, Gee.HashSet<string> dirs) {
            string p = raw_rel.replace ("\\", "/");
            bool is_dir = p.has_suffix ("/");
            while (p.has_suffix ("/")) {
                p = p.substring (0, p.length - 1);
            }
            if (p == "" || p == ".git" || p.has_prefix (".git/")) {
                return;
            }
            if (is_dir && !dirs.contains (p) && !is_nested_git_repo (p)) {
                dirs.add (p);
            }
            // Parents: once one is known, all of its ancestors are too.
            int idx = p.last_index_of_char ('/');
            while (idx > 0) {
                string parent = p.substring (0, idx);
                if (!dirs.add (parent)) {
                    break;
                }
                idx = parent.last_index_of_char ('/');
            }
        }

        private bool is_nested_git_repo (string rel_dir) {
            if (rel_dir == "" || rel_dir == ".git") {
                return rel_dir == ".git";
            }
            var dir_file = work_tree.resolve_relative_path (rel_dir);
            return dir_file.get_child (".git").query_exists (null);
        }

        private bool attach_dir_monitor (string rel_dir) {
            if (stopped || mode == WatchMode.POLLING) {
                return false;
            }
            if (dir_monitors.has_key (rel_dir)) {
                return true;
            }
            if (dir_monitors.size >= budget) {
                switch_to_polling ("watch count reached budget %d".printf (budget));
                return false;
            }

            var target = (rel_dir == "") ? work_tree : work_tree.resolve_relative_path (rel_dir);
            try {
                var monitor = target.monitor_directory (GLib.FileMonitorFlags.WATCH_MOVES, loop_cancel);
                monitor.changed.connect ((file, other, ev) => {
                    on_dir_event (file, other, ev);
                });
                dir_monitors.set (rel_dir, monitor);
                return true;
            } catch (GLib.Error e) {
                switch_to_polling ("monitor_directory failed for '%s': %s".printf (rel_dir, e.message));
                return false;
            }
        }

        /* Collects the event; the ignore check runs once per batch in flush(). */
        private void on_dir_event (GLib.File file, GLib.File? other_file, GLib.FileMonitorEvent ev) {
            if (stopped || mode == WatchMode.POLLING || !is_meaningful_event (ev)) {
                return;
            }
            var candidates = new Gee.ArrayList<string> ();
            bool gitignore_touched = false;
            collect_candidate (work_tree.get_relative_path (file), candidates, ref gitignore_touched);
            if (other_file != null) {
                collect_candidate (work_tree.get_relative_path (other_file), candidates, ref gitignore_touched);
            }
            if (candidates.size == 0) {
                return;
            }
            pending_paths.add_all (candidates);
            if (gitignore_touched) {
                pending_gitignore = true;
            }

            if (ev == GLib.FileMonitorEvent.CREATED || ev == GLib.FileMonitorEvent.MOVED_IN) {
                GLib.File check_file = (ev == GLib.FileMonitorEvent.MOVED_IN && other_file != null) ? other_file : file;
                string? check_rel = work_tree.get_relative_path (check_file);
                if (check_rel != null && check_rel != ".git" && !check_rel.has_prefix (".git/") &&
                    check_file.query_file_type (GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null) == GLib.FileType.DIRECTORY) {
                    pending_new_dirs.add (check_rel);
                }
            }
            schedule_flush ();
        }

        private void schedule_flush () {
            if (flush_source_id != 0 || flushing || stopped) {
                return;
            }
            flush_source_id = GLib.Timeout.add (EVENT_BATCH_MS, () => {
                flush_source_id = 0;
                flush.begin ();
                return GLib.Source.REMOVE;
            });
        }

        private async void flush () {
            if (stopped || mode == WatchMode.POLLING) {
                pending_paths.clear ();
                pending_new_dirs.clear ();
                pending_gitignore = false;
                return;
            }
            flushing = true;
            var paths = pending_paths;
            var new_dirs = pending_new_dirs;
            bool gitignore_touched = pending_gitignore;
            pending_paths = new Gee.HashSet<string> ();
            pending_new_dirs = new Gee.HashSet<string> ();
            pending_gitignore = false;

            try {
                if (new_dirs.size > 0) {
                    var dir_list = new Gee.ArrayList<string> ();
                    foreach (var d in new_dirs) {
                        if (!is_nested_git_repo (d)) {
                            dir_list.add (d);
                        }
                    }
                    var ignored_dirs = yield filter_batch (dir_list);
                    var roots = new Gee.ArrayList<string> ();
                    foreach (var d in dir_list) {
                        if (!ignored_dirs.contains (d)) {
                            roots.add (d);
                        }
                    }
                    if (roots.size > 0 && (yield attach_new_trees (roots, paths))) {
                        gitignore_touched = true;
                    }
                }
                if (stopped || mode == WatchMode.POLLING) {
                    return;
                }

                bool has_non_ignored = false;
                if (paths.size > MAX_FILTER_PATHS) {
                    has_non_ignored = true;
                } else if (paths.size > 0) {
                    var list = new Gee.ArrayList<string> ();
                    list.add_all (paths);
                    var ignored = yield filter_batch (list);
                    foreach (var c in list) {
                        if (!ignored.contains (c)) {
                            has_non_ignored = true;
                            break;
                        }
                    }
                }
                if (stopped) {
                    return;
                }
                if (gitignore_touched) {
                    rebuild_watches.begin ();
                }
                if (has_non_ignored || gitignore_touched) {
                    worktree_changed ();
                }
            } finally {
                flushing = false;
                if (!stopped && (pending_paths.size > 0 || pending_new_dirs.size > 0 || pending_gitignore)) {
                    schedule_flush ();
                }
            }
        }

        /* One `git check-ignore` for the whole list; on error nothing counts as ignored. */
        private async Gee.HashSet<string> filter_batch (Gee.ArrayList<string> paths) {
            if (paths.size == 0) {
                return new Gee.HashSet<string> ();
            }
            try {
                return yield ignore_filter.filter_ignored (paths, loop_cancel);
            } catch (GLib.Error e) {
                return new Gee.HashSet<string> ();
            }
        }

        private static void collect_candidate (string? rel,
                                               Gee.ArrayList<string> candidates,
                                               ref bool gitignore_touched) {
            if (rel == null || rel == "") {
                return;
            }
            string norm = rel.replace ("\\", "/");
            if (norm == ".git" || norm.has_prefix (".git/")) {
                return;
            }
            if (norm == ".gitignore" || norm.has_suffix ("/.gitignore")) {
                gitignore_touched = true;
            }
            if (!candidates.contains (norm)) {
                candidates.add (norm);
            }
        }

        /*
         * Monitors newly created, non-ignored directory trees. Walks breadth-first, one
         * `git check-ignore` per level for all subdirectories found on it; files found are added
         * to `candidates`. Returns true when a .gitignore was found.
         */
        private async bool attach_new_trees (Gee.ArrayList<string> roots, Gee.HashSet<string> candidates) {
            bool found_gitignore = false;
            var level = roots;
            int walked = 0;
            while (level.size > 0 && walked < MAX_WALK_ENTRIES && !stopped && mode == WatchMode.INOTIFY) {
                var next_level = new Gee.ArrayList<string> ();
                foreach (var cur_rel in level) {
                    if (!attach_dir_monitor (cur_rel)) {
                        return found_gitignore;
                    }
                    var cur_dir = work_tree.resolve_relative_path (cur_rel);
                    try {
                        var en = cur_dir.enumerate_children (
                            GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
                            GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                            loop_cancel
                        );
                        GLib.FileInfo? info;
                        while ((info = en.next_file (loop_cancel)) != null && walked < MAX_WALK_ENTRIES) {
                            walked++;
                            string name = info.get_name ();
                            if (name == ".git") {
                                continue;
                            }
                            string child_rel = cur_rel + "/" + name;
                            if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                                if (!is_nested_git_repo (child_rel)) {
                                    next_level.add (child_rel);
                                }
                            } else {
                                if (name == ".gitignore") {
                                    found_gitignore = true;
                                }
                                candidates.add (child_rel);
                            }
                        }
                    } catch (GLib.Error e) {
                        GLib.debug ("New directory walk skipped for '%s': %s", cur_rel, e.message);
                    }
                }
                if (next_level.size == 0) {
                    break;
                }
                var ignored = yield filter_batch (next_level);
                level = new Gee.ArrayList<string> ();
                foreach (var d in next_level) {
                    if (!ignored.contains (d)) {
                        level.add (d);
                    }
                }
            }
            return found_gitignore;
        }

        private static bool is_meaningful_event (GLib.FileMonitorEvent ev) {
            return ev == GLib.FileMonitorEvent.CHANGED ||
                   ev == GLib.FileMonitorEvent.CHANGES_DONE_HINT ||
                   ev == GLib.FileMonitorEvent.DELETED ||
                   ev == GLib.FileMonitorEvent.CREATED ||
                   ev == GLib.FileMonitorEvent.ATTRIBUTE_CHANGED ||
                   ev == GLib.FileMonitorEvent.RENAMED ||
                   ev == GLib.FileMonitorEvent.MOVED_IN ||
                   ev == GLib.FileMonitorEvent.MOVED_OUT;
        }

        private void switch_to_polling (string reason) {
            if (stopped) {
                return;
            }
            GLib.debug ("DirectoryTreeMonitor falling back to POLLING: %s", reason);
            clear_dir_monitors ();
            update_mode (WatchMode.POLLING);
            restart_poll_timer ();
        }

        private void update_mode (WatchMode new_mode) {
            if (mode != new_mode) {
                mode = new_mode;
                mode_changed (new_mode);
            }
        }

        private void restart_poll_timer () {
            cancel_poll_timer ();
            if (stopped || mode != WatchMode.POLLING) {
                return;
            }
            uint interval = poll_interval_override_ms > 0
                ? poll_interval_override_ms
                : (_active ? ACTIVE_POLL_MS : INACTIVE_POLL_MS);
            poll_ticks = 0;
            poll_timer_id = GLib.Timeout.add (interval, () => {
                if (stopped || mode != WatchMode.POLLING) {
                    poll_timer_id = 0;
                    return GLib.Source.REMOVE;
                }
                worktree_changed ();
                // Periodically check whether the tree fits the watch budget again.
                poll_ticks++;
                if (recovery_ticks > 0 && poll_ticks % recovery_ticks == 0) {
                    rebuild_watches.begin ();
                }
                return GLib.Source.CONTINUE;
            });
        }

        private void cancel_poll_timer () {
            if (poll_timer_id != 0) {
                GLib.Source.remove (poll_timer_id);
                poll_timer_id = 0;
            }
        }

        private void clear_dir_monitors () {
            foreach (var m in dir_monitors.values) {
                m.cancel ();
            }
            dir_monitors.clear ();
        }
    }
}
