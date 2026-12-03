namespace NoGit.Services {
    using NoGit.Core;
    using NoGit.Git;

    /**
     * Batched ignore checker backed by `git check-ignore -z --stdin`.
     */
    public class IgnoreFilter : GLib.Object {
        public GitRunner runner { get; construct; }
        public GLib.File work_tree { get; construct; }

        public IgnoreFilter (GitRunner runner, GLib.File work_tree) {
            Object (runner: runner, work_tree: work_tree);
        }

        /**
         * Returns the subset of {@link rel_paths} matched by gitignore rules.
         */
        public async Gee.HashSet<string> filter_ignored (Gee.Collection<string> rel_paths,
                                                         GLib.Cancellable? cancellable = null) throws GLib.Error {
            var ignored = new Gee.HashSet<string> ();
            if (rel_paths.size == 0) {
                return ignored;
            }

            var buf = new GLib.ByteArray ();
            foreach (var rel in rel_paths) {
                if (rel == "") {
                    continue;
                }
                buf.append (rel.data);
                uint8 zero = 0;
                buf.append ({ zero });
            }
            if (buf.len == 0) {
                return ignored;
            }

            var opts = new RunOptions ();
            opts.optional_locks = true;
            opts.stdin_bytes = new GLib.Bytes (buf.data);
            opts.ok_exit_codes = { 0, 1 };

            try {
                var res = yield runner.run (
                    work_tree,
                    { "check-ignore", "-z", "--stdin" },
                    opts,
                    cancellable
                );
                if (res.stdout_bytes != null && res.stdout_bytes.get_size () > 0) {
                    var parts = PathUtil.split_nul (res.stdout_bytes);
                    foreach (var p in parts) {
                        if (p != "") {
                            ignored.add (p);
                        }
                    }
                }
            } catch (GLib.IOError.CANCELLED e) {
                throw e;
            } catch (GLib.Error e) {
                GLib.debug ("IgnoreFilter failed (treating paths as non-ignored): %s", e.message);
            }

            return ignored;
        }
    }
}
