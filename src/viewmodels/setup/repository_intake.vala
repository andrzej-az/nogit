using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * The rules for taking a folder into NoGit: which repository a folder means (a submodule folder
     * chosen with Open… is listed on its own), whether it is already inside a repository, and
     * initialising a new one. The windows and dialogs for this live in RepositoryActions.
     */
    public class RepositoryIntake : GLib.Object {

        /**
         * If {@link candidate_path} is a submodule folder inside an existing parent repository
         * (`.git` file pointing into `/modules/`), returns the canonical path of the enclosing
         * parent repository; otherwise returns `null`.
         */
        public static string? find_parent_repo_of_submodule (string candidate_path) {
            string canon = PathUtil.canonical_path (candidate_path);
            string dot_git = GLib.Path.build_filename (canon, ".git");
            if (!GLib.FileUtils.test (dot_git, GLib.FileTest.EXISTS)
                || GLib.FileUtils.test (dot_git, GLib.FileTest.IS_DIR)) {
                return null;
            }
            string? target = null;
            try {
                string contents;
                if (GLib.FileUtils.get_contents (dot_git, out contents)) {
                    foreach (var line in contents.split ("\n")) {
                        string trimmed = line.strip ();
                        if (trimmed.has_prefix ("gitdir:")) {
                            target = trimmed.substring ("gitdir:".length).strip ();
                            break;
                        }
                    }
                }
            } catch (GLib.FileError e) {
                return null;
            }
            if (target == null || (!("/modules/" in target) && !("\\modules\\" in target))) {
                return null;
            }
            GLib.File? cur = GLib.File.new_for_path (canon).get_parent ();
            while (cur != null) {
                string? cp = cur.get_path ();
                if (cp != null && cur.get_child (".git").query_exists ()) {
                    string? deeper = find_parent_repo_of_submodule (cp);
                    return deeper ?? PathUtil.canonical_path (cp);
                }
                cur = cur.get_parent ();
            }
            return null;
        }

        /**
         * The root of the submodule that {@link path} is in (the folder itself or one below it), or
         * `null` when {@link path} is not inside a submodule.
         */
        public static string? enclosing_submodule_root (string path) {
            string? root = find_enclosing_repo_root (PathUtil.canonical_path (path));
            if (root == null || find_parent_repo_of_submodule (root) == null) {
                return null;
            }
            return PathUtil.canonical_path (root);
        }

        /**
         * Walks {@link path} and its parent directories to find an existing `.git` directory/file.
         * Returns the containing folder path, or `null` when none exists.
         */
        public static string? find_enclosing_repo_root (string path) {
            GLib.File? cur = GLib.File.new_for_path (path);
            while (cur != null) {
                if (cur.get_child (".git").query_exists ()) {
                    return cur.get_path ();
                }
                cur = cur.get_parent ();
            }
            return null;
        }

        /** Returns true if {@link a} and {@link b} refer to the same canonical filesystem path. */
        public static bool is_same_path (string a, string b) {
            return PathUtil.canonical_path (a) == PathUtil.canonical_path (b);
        }

        /**
         * Checks whether {@link path} is inside an existing repository (ancestor `.git`, bare repo,
         * or worktree), returning that repository's root path or `null`.
         */
        public static async string? check_inside_repository (AppServices services, string path,
                                                             GLib.Cancellable? c = null) {
            string? dotgit_root = find_enclosing_repo_root (path);
            if (dotgit_root != null) {
                return dotgit_root;
            }
            if (GLib.FileUtils.test (path, GLib.FileTest.IS_DIR)) {
                try {
                    var info = yield services.backend.open (GLib.File.new_for_path (path), c);
                    var root = info.work_tree ?? info.git_dir;
                    string? root_path = root.get_path ();
                    if (root_path != null && (root_path == path
                        || path.has_prefix (root_path == "/" ? "/" : root_path + "/"))) {
                        return root_path;
                    }
                } catch (GLib.Error e) {
                    // Not inside a repository
                }
            }
            return null;
        }

        /**
         * Initialises a repository at {@link path} and returns its root path. Refuses a folder inside
         * an existing repository unless {@link allow_nested} is true.
         */
        public static async string init_repository (AppServices services, string path,
                                                    string? initial_branch = null,
                                                    bool allow_nested = false,
                                                    GLib.Cancellable? c = null) throws GLib.Error {
            if (!allow_nested) {
                string? enclosing = yield check_inside_repository (services, path, c);
                if (enclosing != null) {
                    throw new GitError.FAILED (
                        "The folder '%s' is already inside repository '%s'.", path, enclosing
                    );
                }
            }
            var info = yield services.operations.init (GLib.File.new_for_path (path), initial_branch, c);
            var root = info.work_tree ?? info.git_dir;
            return root.get_path () ?? path;
        }
    }
}
