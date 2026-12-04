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

        /* Demo mode never touches the disk: "trashing" removes the file from the fake repository. */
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

        public static AppServices create () {
            // Sample dates are relative to a fixed reference time; format them against it.
            NoGit.ViewModels.Format.fixed_now = SampleRepository.reference_now ();
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var backend = new FakeGitBackend (new SampleRepository (main_repository_path ()));
            var services = new AppServices (backend, settings, null, 0, false, false, null, new DemoTrashService (backend));
            seed_registry (services.registry);
            return services;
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
