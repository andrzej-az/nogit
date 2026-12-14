using NoGit.Core;
using NoGit.Git;
using NoGit.Fixtures;

namespace NoGitTests {

    /**
     * Common test harness for running backend contract scenarios against both
     * `CliBackend`+`CliOperations` (real `git` in a temp directory) and `FakeGitBackend`.
     */
    public interface BackendHarness : GLib.Object {
        public abstract string name { get; }
        public abstract GitBackend backend { get; }
        public abstract GitOperations ops { get; }
        public abstract async RepoInfo create_repo (string branch = "main") throws GLib.Error;
        public abstract async RepoInfo create_bare_remote (string name) throws GLib.Error;
        public abstract string remote_url (RepoInfo remote);
        public abstract void write_file (RepoInfo r, string path, string content);
        public abstract void delete_file (RepoInfo r, string path);
        public abstract void remove_worktree_dir (RepoInfo main_repo, GLib.File wt_dir);
        public abstract void cleanup ();
    }

    public class CliHarness : GLib.Object, BackendHarness {
        public string name { get { return "cli"; } }
        public GitBackend backend { get { return cli_backend; } }
        public GitOperations ops { get { return cli_ops; } }

        private RepoBuilder builder;
        private CliBackend cli_backend;
        private CliOperations cli_ops;
        private string global_config_file;
        private string? orig_global_config;
        private string? orig_nosystem;
        private string? orig_author_date;
        private string? orig_committer_date;
        private int64 commit_epoch = 1700000000;

        public CliHarness () {
            builder = new RepoBuilder ();
            global_config_file = Path.build_filename (builder.root_tmp, "global.gitconfig");
            try {
                FileUtils.set_contents (global_config_file, "");
            } catch (GLib.FileError e) {
                error ("CliHarness failed to create global config file: %s", e.message);
            }
            orig_global_config = Environment.get_variable ("GIT_CONFIG_GLOBAL");
            orig_nosystem = Environment.get_variable ("GIT_CONFIG_NOSYSTEM");
            orig_author_date = Environment.get_variable ("GIT_AUTHOR_DATE");
            orig_committer_date = Environment.get_variable ("GIT_COMMITTER_DATE");

            Environment.set_variable ("GIT_CONFIG_GLOBAL", global_config_file, true);
            Environment.set_variable ("GIT_CONFIG_NOSYSTEM", "1", true);
            advance_commit_clock ();

            cli_backend = new CliBackend ();
            cli_ops = new CliOperations (cli_backend);
        }

        private void advance_commit_clock () {
            string date_str = "%s +0000".printf (commit_epoch.to_string ());
            commit_epoch += 60;
            Environment.set_variable ("GIT_AUTHOR_DATE", date_str, true);
            Environment.set_variable ("GIT_COMMITTER_DATE", date_str, true);
        }

        public async RepoInfo create_repo (string branch = "main") throws GLib.Error {
            string dir = builder.new_dir ("repo");
            var info = yield cli_ops.init (File.new_for_path (dir), branch);
            yield cli_ops.set_config (info, "user.name", "Test Author");
            yield cli_ops.set_config (info, "user.email", "author@example.com");
            yield cli_ops.set_config (info, "core.autocrlf", "false");
            return info;
        }

        public async RepoInfo create_bare_remote (string remote_name) throws GLib.Error {
            string dir = builder.new_dir (remote_name + ".git");
            builder.git (dir, { "init", "--bare", "--initial-branch=main" });
            return yield cli_backend.open (File.new_for_path (dir));
        }

        public string remote_url (RepoInfo remote) {
            return remote.git_dir.get_path () ?? remote.git_dir.get_uri ();
        }

        public void write_file (RepoInfo r, string path, string content) {
            advance_commit_clock ();
            string? root = r.work_tree != null ? r.work_tree.get_path () : null;
            if (root == null) {
                error ("CliHarness.write_file requires a working tree");
            }
            builder.write_text (root, path, content);
        }

        public void delete_file (RepoInfo r, string path) {
            string? root = r.work_tree != null ? r.work_tree.get_path () : null;
            if (root == null) {
                error ("CliHarness.delete_file requires a working tree");
            }
            FileUtils.remove (Path.build_filename (root, path));
        }

        private static void remove_dir_tree (string path) {
            if (!FileUtils.test (path, FileTest.EXISTS)) return;
            if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
                try {
                    var dir = GLib.Dir.open (path);
                    string? entry;
                    while ((entry = dir.read_name ()) != null) {
                        remove_dir_tree (Path.build_filename (path, entry));
                    }
                } catch (GLib.Error e) {}
                DirUtils.remove (path);
            } else {
                FileUtils.unlink (path);
            }
        }

        public void remove_worktree_dir (RepoInfo main_repo, GLib.File wt_dir) {
            string? p = wt_dir.get_path ();
            if (p != null) {
                remove_dir_tree (p);
            }
        }

        private static void restore_env (string key, string? orig) {
            if (orig != null) {
                Environment.set_variable (key, orig, true);
            } else {
                Environment.unset_variable (key);
            }
        }

        public void cleanup () {
            restore_env ("GIT_CONFIG_GLOBAL", orig_global_config);
            restore_env ("GIT_CONFIG_NOSYSTEM", orig_nosystem);
            restore_env ("GIT_AUTHOR_DATE", orig_author_date);
            restore_env ("GIT_COMMITTER_DATE", orig_committer_date);
            builder.cleanup ();
        }
    }

    public class FakeHarness : GLib.Object, BackendHarness {
        public string name { get { return "fake"; } }
        public GitBackend backend { get { return fake_backend; } }
        public GitOperations ops { get { return fake_backend; } }

        private FakeGitBackend fake_backend;
        private int repo_seq = 0;

        public FakeHarness () {
            fake_backend = new FakeGitBackend ();
        }

        public async RepoInfo create_repo (string branch = "main") throws GLib.Error {
            var dir = GLib.File.new_for_path ("/fake/repos/repo-%d".printf (++repo_seq));
            var info = yield fake_backend.init (dir, branch);
            yield fake_backend.set_config (info, "user.name", "Test Author");
            yield fake_backend.set_config (info, "user.email", "author@example.com");
            yield fake_backend.set_config (info, "core.autocrlf", "false");
            return info;
        }

        public async RepoInfo create_bare_remote (string remote_name) throws GLib.Error {
            var dir = GLib.File.new_for_path ("/fake/remotes/%s-%d.git".printf (remote_name, ++repo_seq));
            return yield fake_backend.init_bare (dir, "main");
        }

        public string remote_url (RepoInfo remote) {
            return remote.git_dir.get_path () ?? remote.git_dir.get_uri ();
        }

        public void write_file (RepoInfo r, string path, string content) {
            var st = fake_backend.state_for (r);
            st.worktree_files.set (path, new GLib.Bytes (content.data));
            st.rebuild_status ();
        }

        public void delete_file (RepoInfo r, string path) {
            var st = fake_backend.state_for (r);
            st.worktree_files.unset (path);
            st.rebuild_status ();
        }

        public void remove_worktree_dir (RepoInfo main_repo, GLib.File wt_dir) {
            var st = fake_backend.state_for (main_repo);
            string? target = wt_dir.get_path ();
            if (target == null) return;
            for (int i = 0; i < st.worktrees.size; i++) {
                var wt = st.worktrees.get (i);
                if ((wt.path.get_path () ?? "") == target) {
                    st.worktrees.set (i, new WorktreeInfo (
                        wt.path, wt.head, wt.branch, wt.is_main, wt.is_bare, wt.is_detached,
                        wt.is_locked, wt.lock_reason, true, "gitdir file points to non-existent location"
                    ));
                }
            }
        }

        public void cleanup () {
        }
    }

    private class ContractCommitCollector : GLib.Object, CommitSink {
        public Gee.ArrayList<Commit> items = new Gee.ArrayList<Commit> ();
        public void commits (Gee.List<Commit> batch) {
            items.add_all (batch);
        }
    }

    public class ContractHelpers : GLib.Object {

        public static RepoInfo create_repo (BackendHarness h, string branch = "main") {
            RepoInfo? info = null;
            TestAsync.run ((done) => {
                h.create_repo.begin (branch, (o, r) => {
                    try { info = h.create_repo.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info != null);
            return info;
        }

        public static HeadInfo head_of (BackendHarness h, RepoInfo r) {
            HeadInfo? info = null;
            TestAsync.run ((done) => {
                h.backend.head.begin (r, null, (o, res) => {
                    try { info = h.backend.head.end (res); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info != null);
            return info;
        }

        public static StatusSnapshot status_of (BackendHarness h, RepoInfo r) {
            StatusSnapshot? snap = null;
            TestAsync.run ((done) => {
                h.backend.status.begin (r, new StatusOptions (), null, (o, res) => {
                    try { snap = h.backend.status.end (res); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (snap != null);
            return snap;
        }

        public static Gee.List<Ref> refs_of (BackendHarness h, RepoInfo r) {
            Gee.List<Ref>? list = null;
            TestAsync.run ((done) => {
                h.backend.refs.begin (r, null, (o, res) => {
                    try { list = h.backend.refs.end (res); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (list != null);
            return list;
        }

        public static Gee.List<Commit> log_of (BackendHarness h, RepoInfo r, LogQuery? q = null) {
            var sink = new ContractCommitCollector ();
            TestAsync.run ((done) => {
                h.backend.log.begin (r, q ?? new LogQuery (), sink, null, (o, res) => {
                    try { h.backend.log.end (res); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            return sink.items;
        }

        public static Oid commit_file (BackendHarness h, RepoInfo r, string path, string content, string message) {
            h.write_file (r, path, content);
            var paths = new Gee.ArrayList<string> ();
            paths.add (path);
            Oid? oid = null;
            TestAsync.run ((done) => {
                h.ops.stage.begin (r, paths, null, (o, res) => {
                    try {
                        h.ops.stage.end (res);
                        h.ops.commit.begin (r, new CommitRequest () { message = message }, null, (o2, res2) => {
                            try { oid = h.ops.commit.end (res2); done (); } catch (GLib.Error e) { done (e); }
                        });
                    } catch (GLib.Error e) {
                        done (e);
                    }
                });
            });
            assert (oid != null);
            return oid;
        }

        private static char status_char (FileStatus s) {
            switch (s) {
                case FileStatus.MODIFIED: return 'M';
                case FileStatus.ADDED: return 'A';
                case FileStatus.DELETED: return 'D';
                case FileStatus.RENAMED: return 'R';
                case FileStatus.COPIED: return 'C';
                case FileStatus.TYPE_CHANGED: return 'T';
                case FileStatus.UNMERGED: return 'U';
                case FileStatus.UNTRACKED: return '?';
                case FileStatus.IGNORED: return '!';
                default: return ' ';
            }
        }

        public static Gee.TreeSet<string> status_set (StatusSnapshot snap) {
            var set = new Gee.TreeSet<string> ();
            foreach (var e in snap.entries) {
                string code = "%c%c".printf (status_char (e.index_status), status_char (e.worktree_status)).strip ();
                string label = (e.orig_path != null && e.orig_path != "")
                    ? "%s %s->%s".printf (code, e.orig_path, e.path)
                    : "%s %s".printf (code, e.path);
                set.add (label);
            }
            return set;
        }

        public static Gee.TreeSet<string> ref_names (Gee.List<Ref> refs) {
            var set = new Gee.TreeSet<string> ();
            foreach (var rf in refs) {
                set.add (rf.full_name);
            }
            return set;
        }

        public static Ref? find_ref (Gee.List<Ref> refs, string full_name) {
            foreach (var rf in refs) {
                if (rf.full_name == full_name) {
                    return rf;
                }
            }
            return null;
        }
    }
}
