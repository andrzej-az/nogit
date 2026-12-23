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
     *
     * On Windows the operating system watch is a single recursive ReadDirectoryChangesW on the
     * working tree (win32_tree_watch.c), and the per-directory monitors become a set of watched
     * directory names that events are filtered by. This uses no per-folder handles, which on
     * Windows would block renaming or deleting those folders in other programs. `mode` INOTIFY
     * then means "event-driven".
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
        public string? detected_fs_type { get; private set; default = null; }
        public bool is_network_fs { get; private set; default = false; }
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
        public signal void mode_changed (WatchMode new_mode);

#if WINDOWS
        /* Watch budget on Windows: watched directories are only names in a set, not OS handles. */
        public const int WINDOWS_BUDGET = 1000000;

        /* Codes the tree watch passes with a null path (win32_tree_watch.c). */
        private const int TREE_WATCH_OVERFLOW = -1;
        private const int TREE_WATCH_FAILED = -2;

        [CCode (has_target = true)]
        private delegate void TreeWatchFunc (string? rel_path, int action);
        [CCode (cname = "nogit_win32_tree_watch_start")]
        private static extern void* win32_tree_watch_start (string root, TreeWatchFunc func);
        [CCode (cname = "nogit_win32_tree_watch_stop")]
        private static extern void win32_tree_watch_stop (void* watch);
        [CCode (cname = "nogit_win32_fs_type")]
        private static extern string? win32_fs_type (string path);

        /* The one OS watch (null when not running) and the directories whose events count. */
        private void* tree_watch = null;
        private Gee.HashSet<string> watched_dirs = new Gee.HashSet<string> ();
#endif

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
            detected_fs_type = detect_fs_type (work_tree);
            is_network_fs = is_network_fs_type (detected_fs_type);
            unowned string? poll_env = GLib.Environment.get_variable ("NOGIT_TEST_POLL_MS");
            if (poll_env != null && poll_env != "") {
                uint64 parsed_ms = 0;
                if (uint64.try_parse (poll_env, out parsed_ms) && parsed_ms > 0) {
                    poll_interval_override_ms = (uint) parsed_ms;
                }
            }
        }

        public static bool is_network_fs_type (string? fs_type) {
            if (fs_type == null || fs_type == "") {
                return false;
            }
            string low = fs_type.strip ().ascii_down ();
            return low == "nfs" || low == "nfs4"
                || low == "cifs" || low == "smb" || low == "smbfs" || low == "smb3"
                || low == "sshfs" || low == "fuse.sshfs" || low == "fuse.rclone"
                || low == "davfs" || low == "9p" || low == "afs"
                || low == "glusterfs" || low == "ceph" || low == "lustre" || low == "gpfs"
                || low == "remote";  // Windows network drives and UNC shares (detect_fs_type)
        }

        public static string? detect_fs_type (GLib.File dir) {
            unowned string? env_fs = GLib.Environment.get_variable ("NOGIT_TEST_FS_TYPE");
            if (env_fs != null && env_fs.strip () != "") {
                return env_fs.strip ();
            }
            string? path = dir.get_path ();
            if (path == null || path == "") {
                return null;
            }
#if WINDOWS
            return win32_fs_type (path);
#else
            try {
                string mounts_txt;
                if (!GLib.FileUtils.get_contents ("/proc/self/mounts", out mounts_txt)) {
                    return null;
                }
                string? best_fs = null;
                int best_len = -1;
                foreach (unowned string line in mounts_txt.split ("\n")) {
                    string[] parts = line.split (" ");
                    if (parts.length < 3) {
                        continue;
                    }
                    string mnt = parts[1].replace ("\\040", " ");
                    string fs = parts[2];
                    if (mnt == "/" || path == mnt || path.has_prefix (mnt.has_suffix ("/") ? mnt : mnt + "/")) {
                        if (mnt.length > best_len) {
                            best_len = mnt.length;
                            best_fs = fs;
                        }
                    }
                }
                return best_fs;
            } catch (GLib.Error e) {
                return null;
            }
#endif
        }

        public static int compute_default_budget () {
#if WINDOWS
            return WINDOWS_BUDGET;
#else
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
#endif
        }

        public int watched_dir_count () {
#if WINDOWS
            return watched_dirs.size;
#else
            return dir_monitors.size;
#endif
        }

        public void start () {
            if (started || stopped) {
                return;
            }
            started = true;
            if (is_network_fs) {
                switch_to_polling ("network filesystem (%s)".printf (detected_fs_type ?? "remote"));
                return;
            }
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
#if WINDOWS
            stop_tree_watch ();
#endif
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
            if (is_network_fs) {
                switch_to_polling ("network filesystem (%s)".printf (detected_fs_type ?? "remote"));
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

#if WINDOWS
                if (!ensure_tree_watch ()) {
                    switch_to_polling ("ReadDirectoryChangesW unavailable for the working tree");
                    return;
                }
#endif
                // Fits the budget (again): leave POLLING before attaching monitors.
                cancel_poll_timer ();
                update_mode (WatchMode.INOTIFY);
                clear_dir_monitors ();
                int attached = 0;
                foreach (var dir_rel in dirs) {
                    if (!attach_dir_monitor (dir_rel)) {
                        return;
                    }
                    if ((++attached & 63) == 0) {
                        SourceFunc resume_cb = rebuild_watches.callback;
                        GLib.Idle.add ((owned) resume_cb);
                        yield;
                        if (stopped || mode == WatchMode.POLLING) {
                            return;
                        }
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
                var roots = yield runner.run (
                    work_tree,
                    { "ls-files", "-z", "--others", "--exclude-standard", "--directory" },
                    opts,
                    loop_cancel
                );
                string? wt_path = work_tree.get_path ();
                var cancel = loop_cancel;
                GLib.Bytes? f_bytes = files.stdout_bytes;
                GLib.Bytes? r_bytes = roots.stdout_bytes;
                SourceFunc resume_cb = collect_initial_directories.callback;
                new GLib.Thread<bool> ("dir-scan", () => {
                    collect_from_nul_bytes (f_bytes, wt_path, cancel, dirs);
                    collect_from_nul_bytes (r_bytes, wt_path, cancel, dirs);
                    GLib.Idle.add ((owned) resume_cb);
                    return true;
                });
                yield;
            } catch (GLib.Error e) {
                GLib.debug ("ls-files directory scan failed: %s", e.message);
            }
            return dirs;
        }

        private static void collect_from_nul_bytes (
            GLib.Bytes? raw,
            string? wt_path,
            GLib.Cancellable cancel,
            Gee.HashSet<string> dirs
        ) {
            if (raw == null || raw.get_size () == 0) {
                return;
            }
            unowned uint8[] data = raw.get_data ();
            int start = 0;
            for (int i = 0; i < data.length; i++) {
                if (data[i] != 0) {
                    continue;
                }
                if (i > start) {
                    if (cancel.is_cancelled ()) {
                        return;
                    }
                    GLib.Bytes? ignored_raw;
                    string item = PathUtil.decode_bytes (data[start:i], out ignored_raw);
                    add_entry_fast (item, wt_path, dirs);
                }
                start = i + 1;
            }
        }

        private static void add_entry_fast (string raw_rel, string? wt_path, Gee.HashSet<string> dirs) {
            string p = ("\\" in raw_rel) ? raw_rel.replace ("\\", "/") : raw_rel;
            bool is_dir = p.has_suffix ("/");
            while (p.has_suffix ("/")) {
                p = p.substring (0, p.length - 1);
            }
            if (p == "" || p == ".git" || p.has_prefix (".git/")) {
                return;
            }
            if (is_dir && !dirs.contains (p)) {
                bool nested = (wt_path != null)
                    && GLib.FileUtils.test (GLib.Path.build_filename (wt_path, p, ".git"), GLib.FileTest.EXISTS);
                if (!nested) {
                    dirs.add (p);
                }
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
            if (watched_dir_count () >= budget) {
                switch_to_polling ("watch count reached budget %d".printf (budget));
                return false;
            }
#if WINDOWS
            // The recursive tree watch already sees this directory; record that its events count.
            watched_dirs.add (rel_dir);
            return true;
#else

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
#endif
        }

        /* Collects the event; the ignore check runs once per batch in flush(). */
        private void on_dir_event (GLib.File file, GLib.File? other_file, GLib.FileMonitorEvent ev) {
            if (stopped || mode == WatchMode.POLLING || !is_meaningful_event (ev)) {
                return;
            }
            var candidates = new Gee.ArrayList<string> ();
            bool gitignore_touched = false;
            collect_candidate (PathUtil.git_relative_path (work_tree, file), candidates, ref gitignore_touched);
            if (other_file != null) {
                collect_candidate (PathUtil.git_relative_path (work_tree, other_file), candidates, ref gitignore_touched);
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
                string? check_rel = PathUtil.git_relative_path (work_tree, check_file);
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
#if WINDOWS
            stop_tree_watch ();
#endif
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
                // Network filesystems stay on polling; local trees periodically retry watch budget.
                if (!is_network_fs) {
                    poll_ticks++;
                    if (recovery_ticks > 0 && poll_ticks % recovery_ticks == 0) {
                        rebuild_watches.begin ();
                    }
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
#if WINDOWS
            watched_dirs.clear ();
#endif
        }

        /**
         * For a change reported by a recursive tree watch (Windows): whether it counts, i.e. its
         * directory is in `watched_dirs` (`""` is the root), and as which monitor event.
         * `action` is a FILE_ACTION_* code (1 added, 2 removed, 3 modified, 4/5 renamed from/to).
         * Pure, so it is tested on every platform.
         */
        public static bool classify_tree_event (string rel_path,
                                                int action,
                                                Gee.Set<string> watched_dirs,
                                                out GLib.FileMonitorEvent ev) {
            switch (action) {
                case 1:
                case 5:
                    ev = GLib.FileMonitorEvent.CREATED;
                    break;
                case 2:
                case 4:
                    ev = GLib.FileMonitorEvent.DELETED;
                    break;
                default:
                    ev = GLib.FileMonitorEvent.CHANGED;
                    break;
            }
            if (rel_path == "") {
                return false;
            }
            int slash = rel_path.last_index_of_char ('/');
            string parent = (slash > 0) ? rel_path.substring (0, slash) : "";
            return watched_dirs.contains (parent);
        }

#if WINDOWS
        /* Starts the recursive watch on the working tree if it isn't running; false if it can't. */
        private bool ensure_tree_watch () {
            if (tree_watch != null) {
                return true;
            }
            string? root = work_tree.get_path ();
            if (root == null) {
                return false;
            }
            tree_watch = win32_tree_watch_start (root, on_tree_watch_event);
            return tree_watch != null;
        }

        private void stop_tree_watch () {
            if (tree_watch != null) {
                win32_tree_watch_stop (tree_watch);
                tree_watch = null;
            }
        }

        /*
         * One change under the working tree (`/`-separated path, FILE_ACTION_* code), or a lost or
         * failed watch. A change counts only when its directory is watched, which is what
         * having a monitor on that directory means elsewhere.
         */
        private void on_tree_watch_event (string? rel_path, int action) {
            if (stopped || mode == WatchMode.POLLING) {
                return;
            }
            if (action == TREE_WATCH_FAILED) {
                switch_to_polling ("ReadDirectoryChangesW stopped");
                return;
            }
            if (action == TREE_WATCH_OVERFLOW || rel_path == null) {
                worktree_changed ();  // events were lost: let the status refresh find them
                return;
            }
            GLib.FileMonitorEvent ev;
            if (classify_tree_event (rel_path, action, watched_dirs, out ev)) {
                on_dir_event (work_tree.resolve_relative_path (rel_path), null, ev);
            }
        }

        ~DirectoryTreeMonitor () {
            stop_tree_watch ();
        }
#endif
    }
}
