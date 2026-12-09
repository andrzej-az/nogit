using NoGit.Services;
using NoGit.Fixtures;

namespace NoGit.App {

    /**
     * Services over sample data (FakeGitBackend): used by `--demo`, by tests and `--render-all`,
     * and whenever a screen is built without an application. Nothing touches the user's git,
     * settings or repository list: settings use the memory backend, the registry is in memory
     * (seeded with the sample repositories) and the file watcher is off.
     */
    public class DemoServices : GLib.Object {

        /** Work tree of the main sample repository (also its registry entry). */
        public static string main_repository_path () {
            return expand_home (SampleData.repositories ().get (0).path);
        }

        /* Demo mode never touches the disk: "trashing" and worktree writes edit the fake repository. */
        private class DemoTrashService : GLib.Object, TrashService {
            private FakeGitBackend fake;

            public DemoTrashService (FakeGitBackend fake) {
                this.fake = fake;
            }

            public async void trash (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error {
                fake.remove_worktree_file (file);
            }

            public async void delete_permanently (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error {
                fake.remove_worktree_file (file);
            }
        }

        private class DemoWorktreeWriter : GLib.Object, WorktreeWriter {
            private FakeGitBackend fake;

            public DemoWorktreeWriter (FakeGitBackend fake) {
                this.fake = fake;
            }

            public async GLib.FileType file_type (NoGit.Core.RepoInfo r, string path, GLib.Cancellable? c = null) {
                return fake.fake_worktree_file_type (r, path);
            }

            public async WorktreeSnapshot read (NoGit.Core.RepoInfo r, string path, int64 max_bytes = -1, GLib.Cancellable? c = null) throws GLib.Error {
                var ft = fake.fake_worktree_file_type (r, path);
                if (ft == GLib.FileType.SYMBOLIC_LINK) {
                    throw new GLib.IOError.FAILED ("Symbolic links cannot be edited (%s).", path);
                }
                if (ft != GLib.FileType.REGULAR) {
                    throw new GLib.IOError.NOT_FOUND ("%s no longer exists on disk.", path);
                }
                string? etag;
                var bytes = fake.read_fake_worktree (r, path, out etag);
                if (bytes == null) {
                    throw new GLib.IOError.NOT_FOUND ("%s no longer exists on disk.", path);
                }
                if (max_bytes > 0 && (int64) bytes.get_size () > max_bytes) {
                    throw new NoGit.Core.GitError.TOO_LARGE ("File is too large to edit (%zu bytes; limit is %lld).", bytes.get_size (), max_bytes);
                }
                return new WorktreeSnapshot (bytes, 0, 0, etag);
            }

            public async WorktreeSnapshot write (NoGit.Core.RepoInfo r, string path, GLib.Bytes content, WorktreeSnapshot expected, GLib.Cancellable? c = null) throws GLib.Error {
                var ft = fake.fake_worktree_file_type (r, path);
                if (ft != GLib.FileType.REGULAR) {
                    throw new GLib.IOError.NOT_FOUND ("%s no longer exists on disk.", path);
                }
                string? next_etag = fake.write_fake_worktree (r, path, content, expected.etag);
                if (next_etag == null) {
                    throw new GLib.IOError.WRONG_ETAG ("%s changed since it was loaded. Reload before saving.", path);
                }
                return new WorktreeSnapshot (content, 0, 0, next_etag);
            }
        }

        public static AppServices create () {
            // Sample dates are relative to a fixed reference time; format them against it.
            NoGit.ViewModels.Format.fixed_now = SampleRepository.reference_now ();
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var backend = new FakeGitBackend (new SampleRepository (main_repository_path ()));
            backend.primary_state.seed_demo_submodules ();
            var services = new AppServices (
                backend,
                settings,
                null,
                0,
                false,
                false,
                null,
                new DemoTrashService (backend),
                new DemoWorktreeWriter (backend)
            );
            services.agents.persist_to_disk = false;
            seed_registry (services.registry);
            return services;
        }

        public static void seed_demo_agent_sessions (AppServices svc, RepositorySession session) {
            var store = svc.agents.sessions_for (session.repo_key);
            if (store.get_n_items () > 0) {
                return;
            }
            foreach (var sample in SampleData.agent_sessions ()) {
                if (sample.repo != "features-odyssey") {
                    continue;
                }
                var s = new NoGit.Core.AgentSession (sample.id);
                s.provider = NoGit.Core.AgentProviderId.from_id (sample.provider);
                s.title = sample.title;
                s.branch_name = sample.branch;
                s.base_branch = "main";
                s.model = sample.model;
                s.effort = NoGit.Core.AgentEffort.from_id (sample.effort);
                s.sandbox = NoGit.Core.AgentSandboxMode.from_id (sample.sandbox);
                s.worktree_path = sample.worktree;
                s.repo_path = (session.info.work_tree ?? session.info.git_dir).get_path () ?? "";
                if (sample.status == "Running") {
                    s.status = NoGit.Core.AgentSessionStatus.RUNNING;
                } else if (sample.status == "Unread") {
                    s.status = NoGit.Core.AgentSessionStatus.IDLE;
                    s.unread = true;
                } else {
                    s.status = NoGit.Core.AgentSessionStatus.IDLE;
                }
                store.append (s);
                var evs = svc.agents.events_for (session.repo_key, s);
                foreach (string cmd in sample.bash_commands) {
                    evs.add (new NoGit.Core.AgentEvent (
                        NoGit.Core.AgentEventKind.TOOL_USE, null, "Bash", null, cmd
                    ));
                }
                foreach (string tool in sample.tool_uses) {
                    evs.add (new NoGit.Core.AgentEvent (
                        NoGit.Core.AgentEventKind.TOOL_USE, null, tool, null, ""
                    ));
                }
                if (sample.markdown_output != "") {
                    evs.add (new NoGit.Core.AgentEvent (
                        NoGit.Core.AgentEventKind.TEXT_MESSAGE, sample.markdown_output
                    ));
                }
            }
        }

        /* Group order of the mockup; groups not listed here follow in order of appearance. */
        /** File the demo tool windows open for (modified in the sample working tree). */
        public const string TOOL_FILE_PATH = "console/web/templates/propulsion.html";

        private const string[] GROUP_ORDER = { "Orbital Systems", "Ground Systems", "Sandbox" };

        /* The six sample repositories, their groups and favourites, as the mockup shows them. */
        private static void seed_registry (RepositoryRegistry registry) {
            var group_ids = new Gee.HashMap<string, string> ();
            foreach (unowned string name in GROUP_ORDER) {
                group_ids.set (name, registry.create_group (name).id);
            }
            foreach (var repo in SampleData.repositories ()) {
                string? gid = null;
                if (repo.group != "") {
                    if (!group_ids.has_key (repo.group)) {
                        group_ids.set (repo.group, registry.create_group (repo.group).id);
                    }
                    gid = group_ids.get (repo.group);
                }
                var entry = registry.add (expand_home (repo.path), repo.name, gid);
                entry.last_branch = repo.branch;
                registry.set_favorite (entry, repo.favorite);
            }
        }

        private static string expand_home (string path) {
            if (path == "~" || path.has_prefix ("~/")) {
                return GLib.Environment.get_home_dir () + path.substring (1);
            }
            return path;
        }
    }
}
