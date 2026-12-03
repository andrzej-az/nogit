namespace NoGit.Services {
    using NoGit.Core;

    /**
     * Repository candidate discovered by {@link RepositoryDiscovery}.
     */
    public class DiscoveryCandidate : GLib.Object {
        public string path { get; construct; }
        public string name { get; construct; }
        public bool is_worktree { get; construct; }
        public bool is_submodule { get; construct; }
        public string? parent_repo_path { get; construct; }

        public DiscoveryCandidate (string path,
                                   bool is_worktree = false,
                                   bool is_submodule = false,
                                   string? parent_repo_path = null) {
            string base_name = GLib.Path.get_basename (path);
            Object (
                path: path,
                name: (base_name != "" ? base_name : path),
                is_worktree: is_worktree,
                is_submodule: is_submodule,
                parent_repo_path: parent_repo_path
            );
        }
    }

    /**
     * Recursively scans directory roots on a worker thread for git repositories,
     * linked worktrees, and submodules while skipping build/vendor trees and symlink loops.
     */
    public class RepositoryDiscovery : GLib.Object {
        public GLib.ListStore results { get; private set; }
        public int directories_visited { get; private set; default = 0; }
        public bool scanning { get; private set; default = false; }

        public signal void candidate_found (DiscoveryCandidate candidate);
        public signal void finished ();

        construct {
            results = new GLib.ListStore (typeof (DiscoveryCandidate));
        }

        public async void scan (Gee.List<GLib.File> roots, GLib.Cancellable? cancellable = null) throws GLib.Error {
            results.remove_all ();
            directories_visited = 0;
            scanning = true;

            var root_paths = new Gee.ArrayList<string> ();
            foreach (var r in roots) {
                string? p = r.get_path ();
                if (p != null && p != "") {
                    root_paths.add (p);
                }
            }

            try {
                yield AsyncUtil.run_in_thread<bool> (() => {
                    var visited_canon = new Gee.HashSet<string> ();
                    var found_canon = new Gee.HashSet<string> ();
                    int count = 0;
                    foreach (var rp in root_paths) {
                        if (cancellable != null && cancellable.is_cancelled ()) {
                            break;
                        }
                        scan_dir_sync (rp, visited_canon, found_canon, ref count, cancellable, false, null);
                    }
                    post_visited (count);
                    return true;
                }, cancellable);
            } finally {
                scanning = false;
                finished ();
            }
        }

        private void scan_dir_sync (string dir_path,
                                    Gee.HashSet<string> visited_canon,
                                    Gee.HashSet<string> found_canon,
                                    ref int count,
                                    GLib.Cancellable? cancellable,
                                    bool forced_submodule,
                                    string? parent_repo) {
            if (cancellable != null && cancellable.is_cancelled ()) {
                return;
            }
            if (!GLib.FileUtils.test (dir_path, GLib.FileTest.IS_DIR)) {
                return;
            }

            string canon = PathUtil.canonical_path (dir_path);
            if (visited_canon.contains (canon)) {
                return;
            }
            visited_canon.add (canon);

            count++;
            if ((count & 31) == 0) {
                post_visited (count);
            }

            string dot_git = GLib.Path.build_filename (canon, ".git");
            if (GLib.FileUtils.test (dot_git, GLib.FileTest.EXISTS)) {
                bool is_wt = false;
                bool is_sub = forced_submodule;
                if (!GLib.FileUtils.test (dot_git, GLib.FileTest.IS_DIR)) {
                    string? gitdir_target = read_gitdir_pointer (dot_git);
                    if (gitdir_target != null) {
                        if (gitdir_target.contains ("/worktrees/") || gitdir_target.contains ("\\worktrees\\")) {
                            is_wt = true;
                        } else if (gitdir_target.contains ("/modules/") || gitdir_target.contains ("\\modules\\")) {
                            is_sub = true;
                        }
                    }
                }
                if (!found_canon.contains (canon)) {
                    found_canon.add (canon);
                    post_candidate (new DiscoveryCandidate (canon, is_wt, is_sub, parent_repo));
                }

                // Descend only into declared submodules (if any) rather than the repo tree.
                var sub_paths = parse_gitmodules_paths (canon);
                foreach (var rel_sub in sub_paths) {
                    string full_sub = GLib.Path.build_filename (canon, rel_sub);
                    scan_dir_sync (full_sub, visited_canon, found_canon, ref count, cancellable, true, canon);
                }
                return;
            }

            try {
                var dir = GLib.Dir.open (canon, 0);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    if (cancellable != null && cancellable.is_cancelled ()) {
                        break;
                    }
                    if (should_skip_dir_name (name)) {
                        continue;
                    }
                    string child = GLib.Path.build_filename (canon, name);
                    if (GLib.FileUtils.test (child, GLib.FileTest.IS_SYMLINK)) {
                        continue;
                    }
                    if (GLib.FileUtils.test (child, GLib.FileTest.IS_DIR)) {
                        scan_dir_sync (child, visited_canon, found_canon, ref count, cancellable, false, null);
                    }
                }
            } catch (GLib.FileError e) {
                GLib.debug ("Skipping unreadable directory '%s': %s", canon, e.message);
            }
        }

        private static bool should_skip_dir_name (string name) {
            if (name.has_prefix (".")) {
                return true;
            }
            if (name == "node_modules" || name == "target" ||
                name == "build" || name.has_prefix ("build-")) {
                return true;
            }
            return false;
        }

        private static string? read_gitdir_pointer (string dot_git_file) {
            try {
                string contents;
                if (GLib.FileUtils.get_contents (dot_git_file, out contents)) {
                    foreach (var line in contents.split ("\n")) {
                        string trimmed = line.strip ();
                        if (trimmed.has_prefix ("gitdir:")) {
                            return trimmed.substring ("gitdir:".length).strip ();
                        }
                    }
                }
            } catch (GLib.FileError e) {
                // Ignore unreadable .git file.
            }
            return null;
        }

        private static Gee.ArrayList<string> parse_gitmodules_paths (string repo_root) {
            var paths = new Gee.ArrayList<string> ();
            string gm = GLib.Path.build_filename (repo_root, ".gitmodules");
            if (!GLib.FileUtils.test (gm, GLib.FileTest.IS_REGULAR)) {
                return paths;
            }
            try {
                var kf = new GLib.KeyFile ();
                kf.load_from_file (gm, GLib.KeyFileFlags.NONE);
                foreach (var grp in kf.get_groups ()) {
                    if (kf.has_key (grp, "path")) {
                        string p = kf.get_string (grp, "path").strip ();
                        if (p != "" && !p.has_prefix ("/") && !p.contains ("..")) {
                            paths.add (p);
                        }
                    }
                }
            } catch (GLib.Error e) {
                GLib.debug ("Failed parsing '%s': %s", gm, e.message);
            }
            return paths;
        }

        private void post_candidate (DiscoveryCandidate cand) {
            GLib.MainContext.default ().invoke (() => {
                results.append (cand);
                candidate_found (cand);
                return GLib.Source.REMOVE;
            });
        }

        private void post_visited (int count) {
            GLib.MainContext.default ().invoke (() => {
                directories_visited = count;
                return GLib.Source.REMOVE;
            });
        }
    }
}
