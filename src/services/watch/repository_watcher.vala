namespace NoGit.Services {
    using NoGit.Core;
    using NoGit.Git;

    /**
     * Watches a repository's git metadata directories (`git_dir`, `common_dir`, `refs/`,
     * `logs/refs/stash`) and working tree, debouncing filesystem bursts into coalesced
     * {@link RefreshScope} change signals and supporting write-job suspension.
     */
    public class RepositoryWatcher : GLib.Object {
        public RepoInfo info { get; construct; }
        public GitRunner runner { get; construct; }
        public uint debounce_ms { get; construct; }
        public uint max_delay_ms { get; construct; }
        public int budget_override { get; construct; }

        public DirectoryTreeMonitor? tree_monitor { get; private set; default = null; }
        public bool is_network_polling { get; private set; default = false; }
        public string? network_fs_type { get; private set; default = null; }

        private Debouncer debouncer;
        private RefreshScope pending_scope = RefreshScope.NONE;
        private int suspend_depth = 0;
        private bool started = false;
        private bool stopped = false;

        private Gee.HashMap<string, GLib.FileMonitor> git_monitors = new Gee.HashMap<string, GLib.FileMonitor> ();
        private GLib.Cancellable loop_cancel = new GLib.Cancellable ();

        public signal void changed (RefreshScope scope);

        public RepositoryWatcher (RepoInfo info,
                                  GitRunner runner,
                                  uint debounce_ms = WATCH_DEBOUNCE_MS,
                                  uint max_delay_ms = 2000,
                                  int budget_override = -1) {
            Object (
                info: info,
                runner: runner,
                debounce_ms: debounce_ms,
                max_delay_ms: max_delay_ms,
                budget_override: budget_override
            );
        }

        construct {
            debouncer = new Debouncer (debounce_ms, max_delay_ms);
            debouncer.triggered.connect (() => {
                // While suspended the accumulated scope is kept for resume().
                if (stopped || suspend_depth > 0) {
                    return;
                }
                var scope = pending_scope;
                pending_scope = RefreshScope.NONE;
                if (scope != RefreshScope.NONE) {
                    changed (scope);
                }
            });
        }

        public void start () {
            if (started || stopped) {
                return;
            }
            started = true;

            string? fs = DirectoryTreeMonitor.detect_fs_type (info.work_tree ?? info.git_dir);
            if (DirectoryTreeMonitor.is_network_fs_type (fs)) {
                network_fs_type = fs;
                is_network_polling = true;
            }

            if (!is_network_polling) {
                watch_single_git_dir (info.git_dir);

                string git_path = info.git_dir.get_path ();
                string common_path = info.common_dir.get_path ();
                if (common_path != git_path) {
                    watch_single_git_dir (info.common_dir);
                }

                var refs_dir = info.common_dir.get_child ("refs");
                if (refs_dir.query_exists (null)) {
                    watch_refs_tree (refs_dir);
                }

                var logs_dir = info.common_dir.get_child ("logs");
                if (logs_dir.query_exists (null)) {
                    watch_single_git_dir (logs_dir);
                }
                var logs_refs_dir = logs_dir.get_child ("refs");
                if (logs_refs_dir.query_exists (null)) {
                    watch_single_git_dir (logs_refs_dir);
                }

                var modules_dir = info.common_dir.get_child ("modules");
                if (modules_dir.query_exists (null)) {
                    watch_modules_tree (modules_dir);
                }

                // Worktrees added or removed by any program (not their contents).
                var worktrees_dir = info.common_dir.get_child ("worktrees");
                if (worktrees_dir.query_exists (null)) {
                    watch_single_git_dir (worktrees_dir);
                }
            }

            if (!info.is_bare && info.work_tree != null && info.work_tree.query_exists (null)) {
                tree_monitor = new DirectoryTreeMonitor (
                    info.work_tree,
                    info.git_dir,
                    info.common_dir,
                    runner,
                    budget_override
                );
                tree_monitor.worktree_changed.connect (() => {
                    accumulate_scope (is_network_polling
                        ? (RefreshScope.STATUS | RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATE)
                        : RefreshScope.STATUS);
                });
                tree_monitor.start ();
            }
        }

        public void stop () {
            if (stopped) {
                return;
            }
            stopped = true;
            loop_cancel.cancel ();
            debouncer.cancel ();
            pending_scope = RefreshScope.NONE;

            if (tree_monitor != null) {
                tree_monitor.stop ();
            }
            foreach (var m in git_monitors.values) {
                m.cancel ();
            }
            git_monitors.clear ();
        }

        /**
         * Holds back change delivery (a write job is running). Changes keep being classified and
         * accumulated, including ones still in the debounce window, and resume() delivers them
         * together with the job's own scope as one refresh.
         */
        public void suspend () {
            suspend_depth++;
            if (suspend_depth == 1) {
                debouncer.cancel ();
            }
        }

        public void resume (RefreshScope scope_on_resume = RefreshScope.NONE) {
            if (suspend_depth <= 0) {
                return;
            }
            suspend_depth--;
            pending_scope |= scope_on_resume;
            if (suspend_depth == 0) {
                var scope = pending_scope;
                pending_scope = RefreshScope.NONE;
                if (!stopped && scope != RefreshScope.NONE) {
                    changed (scope);
                }
            }
        }

        private void accumulate_scope (RefreshScope scope) {
            if (stopped || scope == RefreshScope.NONE) {
                return;
            }
            pending_scope |= scope;
            if (suspend_depth == 0) {
                debouncer.trigger ();
            }
        }

        private Gee.ArrayList<GLib.File> embedded_git_dirs = new Gee.ArrayList<GLib.File> ();

        /**
         * Watches `.git` directories embedded in submodule working trees (not absorbed into
         * `.git/modules/`). The work-tree monitor skips nested repositories, so without this a
         * commit inside such a submodule raises no refresh. Events map like
         * `.git/modules/<name>/…`: HEAD, refs and config → SUBMODULES; index → SUBMODULES | STATUS.
         */
        public void watch_embedded_git_dirs (Gee.Collection<string> git_dir_paths) {
            if (stopped || is_network_polling) {
                return;
            }
            foreach (string path in git_dir_paths) {
                var dir = GLib.File.new_for_path (path);
                bool known = false;
                foreach (var d in embedded_git_dirs) {
                    if (d.equal (dir)) {
                        known = true;
                        break;
                    }
                }
                if (known || !GLib.FileUtils.test (path, GLib.FileTest.IS_DIR)) {
                    continue;
                }
                embedded_git_dirs.add (dir);
                watch_single_git_dir (dir);
                var refs_dir = dir.get_child ("refs");
                if (refs_dir.query_exists (null)) {
                    watch_refs_tree (refs_dir);
                }
            }
        }

        private void watch_refs_tree (GLib.File root_dir) {
            watch_single_git_dir (root_dir);
            try {
                var en = root_dir.enumerate_children (
                    GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                    loop_cancel
                );
                GLib.FileInfo? fi;
                while ((fi = en.next_file (loop_cancel)) != null) {
                    if (fi.get_file_type () == GLib.FileType.DIRECTORY) {
                        watch_refs_tree (root_dir.get_child (fi.get_name ()));
                    }
                }
            } catch (GLib.Error e) {
                GLib.debug ("refs subtree scan skipped for %s: %s", root_dir.get_path () ?? "", e.message);
            }
        }

        private void watch_modules_tree (GLib.File root_dir) {
            if (stopped) {
                return;
            }
            watch_single_git_dir (root_dir);
            try {
                var en = root_dir.enumerate_children (
                    GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                    loop_cancel
                );
                GLib.FileInfo? fi;
                while ((fi = en.next_file (loop_cancel)) != null) {
                    if (fi.get_file_type () != GLib.FileType.DIRECTORY) {
                        continue;
                    }
                    string name = fi.get_name ();
                    if (name == "objects" || name == "logs" || name == "hooks"
                        || name == "info" || name == "fsmonitor--daemon"
                        || name == "rr-cache" || name == "svn") {
                        continue;
                    }
                    var child = root_dir.get_child (name);
                    if (child.get_child ("HEAD").query_exists (loop_cancel)) {
                        watch_single_git_dir (child);
                        var refs_sub = child.get_child ("refs");
                        if (refs_sub.query_exists (loop_cancel)) {
                            watch_refs_tree (refs_sub);
                        }
                        var nested_mods = child.get_child ("modules");
                        if (nested_mods.query_exists (loop_cancel)) {
                            watch_modules_tree (nested_mods);
                        }
                    } else if (name == "refs" && root_dir.get_child ("HEAD").query_exists (loop_cancel)) {
                        watch_refs_tree (child);
                    } else {
                        watch_modules_tree (child);
                    }
                }
            } catch (GLib.Error e) {
                GLib.debug ("modules subtree scan skipped for %s: %s", root_dir.get_path () ?? "", e.message);
            }
        }

        private void watch_single_git_dir (GLib.File dir) {
            if (stopped) {
                return;
            }
            string? key = dir.get_path ();
            if (key == null || git_monitors.has_key (key)) {
                return;
            }
            try {
                var m = dir.monitor_directory (GLib.FileMonitorFlags.WATCH_MOVES, loop_cancel);
                m.changed.connect ((file, other, ev) => {
                    handle_git_event (file, other, ev);
                });
                git_monitors.set (key, m);
            } catch (GLib.Error e) {
                GLib.debug ("Failed to monitor git dir %s: %s", key, e.message);
            }
        }

        private void handle_git_event (GLib.File file,
                                       GLib.File? other_file,
                                       GLib.FileMonitorEvent ev) {
            if (stopped) {
                return;
            }

            if (ev == GLib.FileMonitorEvent.CREATED || ev == GLib.FileMonitorEvent.MOVED_IN) {
                GLib.File dir_cand = (ev == GLib.FileMonitorEvent.MOVED_IN && other_file != null) ? other_file : file;
                if (dir_cand.query_exists (null) &&
                    dir_cand.query_file_type (GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null) == GLib.FileType.DIRECTORY) {
                    maybe_attach_dynamic_git_subdir (dir_cand);
                }
            }

            RefreshScope combined = RefreshScope.NONE;
            combined |= classify_git_file (file);
            if (other_file != null) {
                combined |= classify_git_file (other_file);
            }

            if (combined != RefreshScope.NONE) {
                accumulate_scope (combined);
            }
        }

        private void maybe_attach_dynamic_git_subdir (GLib.File dir) {
            string? rel_common = PathUtil.git_relative_path (info.common_dir, dir);
            if (rel_common == null) {
                foreach (var d in embedded_git_dirs) {
                    string? sub_rel = PathUtil.git_relative_path (d, dir);
                    if (sub_rel != null && (sub_rel == "refs" || sub_rel.has_prefix ("refs/"))) {
                        watch_refs_tree (dir);
                        return;
                    }
                }
            }
            if (rel_common != null) {
                string norm = rel_common.replace ("\\", "/");
                if (norm == "modules" || norm.has_prefix ("modules/")) {
                    if (!("/objects" in norm || "/logs" in norm || "/hooks" in norm || "/info" in norm)) {
                        watch_modules_tree (dir);
                    }
                } else if (norm == "refs" || norm.has_prefix ("refs/")) {
                    watch_refs_tree (dir);
                } else if (norm == "worktrees") {
                    watch_single_git_dir (dir);
                } else if (norm == "logs" || norm == "logs/refs") {
                    watch_single_git_dir (dir);
                    if (norm == "logs" && dir.get_child ("refs").query_exists (null)) {
                        watch_single_git_dir (dir.get_child ("refs"));
                    }
                }
            }
        }

        public RefreshScope classify_git_file (GLib.File file) {
            string? rel = PathUtil.git_relative_path (info.git_dir, file);
            if (rel == null) {
                rel = PathUtil.git_relative_path (info.common_dir, file);
            }
            if (rel == null) {
                foreach (var d in embedded_git_dirs) {
                    string? sub_rel = PathUtil.git_relative_path (d, file);
                    if (sub_rel != null) {
                        return RefreshScope.for_git_path ("modules/embedded/" + sub_rel);
                    }
                    if (d.equal (file)) {
                        return RefreshScope.NONE;
                    }
                }
                return RefreshScope.NONE;
            }
            return RefreshScope.for_git_path (rel);
        }
    }
}
