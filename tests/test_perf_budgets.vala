using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;
using NoGit.Fixtures;

namespace NoGitTests {

    private delegate bool PerfCondPred ();

    private static void wait_perf (string label, owned PerfCondPred fn, int timeout_ms = 20000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        uint tick = GLib.Timeout.add (20, () => GLib.Source.CONTINUE);
        while (!fn () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (true);
        }
        GLib.Source.remove (tick);
        if (!fn ()) {
            error ("Perf setup timed out waiting for: %s", label);
        }
    }

    private static string make_perf_tmp (string prefix = "nogit-perf-") {
        try {
            return GLib.DirUtils.make_tmp (prefix + "XXXXXX");
        } catch (GLib.FileError e) {
            error ("Failed to create perf temp dir: %s", e.message);
        }
    }

    private static void rm_perf_tree (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            FileUtils.chmod (path, 0755);
            try {
                var dir = Dir.open (path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    rm_perf_tree (Path.build_filename (path, name));
                }
            } catch (GLib.FileError e) {
                // ignore
            }
            DirUtils.remove (path);
        } else if (FileUtils.test (path, FileTest.EXISTS)) {
            FileUtils.chmod (path, 0644);
            FileUtils.unlink (path);
        }
    }

    private static void fast_import_commits (
        string repo,
        string branch,
        int start_num,
        int total_count,
        string? parent_ref = null,
        bool per_branch_file = false
    ) {
        var launcher = new GLib.SubprocessLauncher (
            GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
        );
        launcher.set_cwd (repo);
        launcher.setenv ("LC_ALL", "C", true);
        var stream = new GLib.StringBuilder ();
        string last_mark = "";
        int64 base_epoch = 1700000000;
        for (int i = 0; i < total_count; i++) {
            int n = start_num + i;
            int mark = i + 1;
            stream.append_printf ("commit refs/heads/%s\n", branch);
            stream.append_printf ("mark :%d\n", mark);
            stream.append_printf ("committer Perf <perf@example.com> %d +0000\n", (int) (base_epoch + n));
            string msg = "Commit %05d\n".printf (n);
            stream.append_printf ("data %d\n%s\n", msg.length, msg);
            if (i == 0 && parent_ref != null) {
                stream.append_printf ("from %s\n", parent_ref);
            } else if (i > 0) {
                stream.append_printf ("from %s\n", last_mark);
            }
            if (per_branch_file || i % 1000 == 0 || i == total_count - 1) {
                string fname = per_branch_file ? ("file_%s.txt".printf (branch.replace ("/", "_"))) : "counter.txt";
                string payload = "rev-%05d\n".printf (n);
                stream.append_printf ("M 100644 inline %s\n", fname);
                stream.append_printf ("data %d\n%s\n", payload.length, payload);
            }
            last_mark = ":%d".printf (mark);
        }
        stream.append ("done\n");
        try {
            var proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            string out_s, err_s;
            proc.communicate_utf8 (stream.str, null, out out_s, out err_s);
            if (!proc.get_successful ()) {
                error ("fast-import failed: %s", err_s);
            }
        } catch (GLib.Error e) {
            error ("fast-import spawn failed: %s", e.message);
        }
    }

    private static void import_branch_files (string repo, string branch, string prefix, int count, int64 epoch) {
        var launcher = new GLib.SubprocessLauncher (
            GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
        );
        launcher.set_cwd (repo);
        launcher.setenv ("LC_ALL", "C", true);
        var stream = new GLib.StringBuilder ();
        stream.append_printf ("commit refs/heads/%s\n", branch);
        stream.append_printf ("committer Perf <perf@example.com> %d +0000\n", (int) epoch);
        string msg = "Import %s\n".printf (branch);
        stream.append_printf ("data %d\n%s\n", msg.length, msg);
        for (int i = 0; i < count; i++) {
            string payload = "%s-%04d\n".printf (prefix, i);
            stream.append_printf ("M 100644 inline switch/f%04d.txt\n", i);
            stream.append_printf ("data %d\n%s\n", payload.length, payload);
        }
        stream.append ("done\n");
        try {
            var proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            string out_s, err_s;
            proc.communicate_utf8 (stream.str, null, out out_s, out err_s);
            if (!proc.get_successful ()) {
                error ("fast-import failed: %s", err_s);
            }
        } catch (GLib.Error e) {
            error ("fast-import spawn failed: %s", e.message);
        }
    }

    private class PerfShellProvider : GLib.Object, AgentProvider {
        private AgentProviderDescriptor _desc;
        private string[] argv;
        private AgentProvider? delegate_parser;

        public PerfShellProvider (string[] argv, AgentProvider? delegate_parser = null) {
            this.argv = argv;
            this.delegate_parser = delegate_parser;
            _desc = new AgentProviderDescriptor (
                AgentProviderId.CLAUDE_CODE, "PerfShell", "bash", false, "test", { "test" }
            );
        }

        public AgentProviderId id { get { return AgentProviderId.CLAUDE_CODE; } }
        public AgentProviderDescriptor descriptor { get { return _desc; } }

        public async AgentProviderDescriptor detect (string? custom_path = null, GLib.Cancellable? c = null) {
            return _desc;
        }

        public string[] build_command (AgentRunRequest req, string? resolved_binary) {
            return argv;
        }

        public void parse_output_line (string line, Gee.List<AgentEvent> out_events, ref string? provider_session_id) {
            if (delegate_parser != null) {
                delegate_parser.parse_output_line (line, out_events, ref provider_session_id);
            } else {
                out_events.add (new AgentEvent (AgentEventKind.PROGRESS, line));
            }
        }
    }

    private static void test_perf_similarity_20k () {
        string[] needle = {
            "public int compute_delta (int a, int b) {",
            "    int sum = a + b;",
            "    return sum * 2;",
            "}"
        };
        var big = new string[20000];
        for (int i = 0; i < 20000; i++) {
            big[i] = "line number %d filler padding value".printf (i);
        }
        big[15430] = needle[0];
        big[15431] = needle[1];
        big[15432] = needle[2];
        big[15433] = needle[3];

        PerfBudget.check ("similarity_20k", 100 * 1000, () => {
            int bs, be;
            int64 t0 = GLib.get_monotonic_time ();
            double sim = Similarity.best_window (needle, big, false, out bs, out be);
            int64 dt = GLib.get_monotonic_time () - t0;
            assert (sim >= 0.99 && bs == 15431 && be == 15434);
            return dt;
        });
    }

    private static void test_perf_graph_layout_100k () {
        int count = 100000;
        var commits = new Gee.ArrayList<Commit> ();
        var sig = new Signature ("Test", "test@example.com", new DateTime.now_utc ());
        var oids = new Oid[count];
        for (int i = 0; i < count; i++) {
            oids[i] = Oid.parse ("%040x".printf (count - i));
        }
        for (int i = 0; i < count; i++) {
            var parents = new Gee.ArrayList<Oid?> ();
            if (i + 1 < count) {
                parents.add (oids[i + 1]);
            }
            if (i % 50 == 0 && i + 5 < count) {
                parents.add (oids[i + 5]);
            }
            commits.add (new Commit (oids[i], parents, sig, sig, "commit"));
        }

        PerfBudget.check ("graph_layout_100k", 300 * 1000, () => {
            var layout = new GraphLayout ();
            int64 t0 = GLib.get_monotonic_time ();
            var rows = layout.add (commits);
            int64 dt = GLib.get_monotonic_time () - t0;
            assert (rows.size == count);
            return dt;
        });
    }

    private static void test_perf_cli_stage_6000_files_stall () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            builder.commit_file (repo, "init.txt", "init\n", "init");
            var paths = new Gee.ArrayList<string> ();
            for (int i = 0; i < 6000; i++) {
                string name = "bulk/f%04d.txt".printf (i);
                builder.write_text (repo, name, "item %d\n".printf (i));
                paths.add (name);
            }
            var cli = new CliBackend ();
            var ops = new CliOperations (cli);
            RepoInfo? info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (repo), null, (o, r) => {
                    try { info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info != null);

            PerfBudget.check ("cli_stage_6000_files_stall", 50 * 1000, () => {
                var meter = new PerfStallMeter ();
                meter.start ();
                TestAsync.run ((done) => {
                    ops.stage.begin (info, paths, null, (o, r) => {
                        try { ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                }, 60000);
                meter.stop ();
                builder.git (repo, { "reset", "-q" });
                return meter.max_gap_us;
            });
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_perf_investigate_20k_and_reflog_5k_vm () {
        var rb = new RepoBuilder ();
        try {
            // 1. 20k-line blame + search in InvestigateService
            string dir = rb.new_dir ("vm-inv-20k");
            rb.git (dir, { "init", "-b", "main" });
            var big_sb = new GLib.StringBuilder ();
            for (int i = 1; i <= 20000; i++) {
                if (i == 12345) {
                    big_sb.append ("    public int unique_perf_token_probe_20k (int n) { return n + 42; }\n");
                } else {
                    big_sb.append_printf ("    int line_padding_value_%d = %d;\n", i, i);
                }
            }
            rb.commit_file (dir, "big_20k.vala", big_sb.str, "Add 20k line file");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? sess = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                    try { sess = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sess != null);
            var inv_svc = new InvestigateService (sess, settings);

            int runs = PerfBudget.configured_runs ();
            var blame_samples = new int64[runs];
            var search_samples = new int64[runs];
            for (int i = 0; i < runs; i++) {
                InvestigateBlameData? bdata = null;
                int64 tb = GLib.get_monotonic_time ();
                TestAsync.run ((done) => {
                    inv_svc.load_file_blame.begin ("big_20k.vala", null, true, false, null, (o, r) => {
                        try { bdata = inv_svc.load_file_blame.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                blame_samples[i] = GLib.get_monotonic_time () - tb;
                assert (bdata != null && bdata.lines.length == 20000);

                Gee.ArrayList<InvestigateHit>? big_hits = null;
                int64 ts = GLib.get_monotonic_time ();
                TestAsync.run ((done) => {
                    inv_svc.investigate_range.begin (
                        "big_20k.vala", null, bdata.lines, 12345, 12345, true, false, 50, null,
                        (o, r) => {
                            try { big_hits = inv_svc.investigate_range.end (r); done (); } catch (GLib.Error e) { done (e); }
                        }
                    );
                });
                search_samples[i] = GLib.get_monotonic_time () - ts;
                assert (big_hits != null && big_hits.size >= 1);
            }
            PerfBudget.assert_within ("investigate_20k_blame_vm", 500 * 1000, blame_samples);
            PerfBudget.assert_within ("investigate_20k_search_vm", 3000 * 1000, search_samples);

            PerfBudget.check ("investigate_cancel_vm", 100 * 1000, () => {
                var ivm = new InvestigateViewModel (sess, settings,
                    new FileTarget ("big_20k.vala", null, null, false, false, 1, 1));
                int64 t_can = GLib.get_monotonic_time ();
                ivm.select_lines (1, 1);
                ivm.cancel_active ();
                int64 dt = GLib.get_monotonic_time () - t_can;
                ivm.dispose_vm ();
                return dt;
            }, runs);

            // 2. 5k reflog entries in GraphPanelViewModel
            string dir5k = rb.new_dir ("vm-reflog-5k");
            rb.git (dir5k, { "init", "-b", "main" });
            rb.commit_file (dir5k, "k.txt", "0\n", "Zero");
            string c0 = rb.git (dir5k, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (dir5k, "k.txt", "1\n", "One");
            string c1 = rb.git (dir5k, { "rev-parse", "HEAD" }).strip ();
            var rsb = new GLib.StringBuilder ();
            string zero = "0000000000000000000000000000000000000000";
            for (int i = 0; i < 5000; i++) {
                string from_h = (i == 0) ? zero : c0;
                rsb.append_printf ("%s %s Test <t@e> 170000%04d +0000\tcheckout: step %d\n", from_h, c1, i, i);
            }
            GLib.FileUtils.set_contents (Path.build_filename (dir5k, ".git", "logs", "HEAD"), rsb.str);

            RepositorySession? sess5k = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path (dir5k), null, (o, r) => {
                    try { sess5k = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sess5k != null);
            wait_perf ("reflog 5k repo ready", () => !sess5k.is_refreshing);
            drain_pending ();

            PerfBudget.check ("reflog_5k_graph_vm", 300 * 1000, () => {
                drain_pending ();
                int64 t0 = GLib.get_monotonic_time ();
                var g5k = new GraphPanelViewModel (sess5k, settings, null, "HEAD");
                wait_perf ("reflog 5k graph vm", () => !g5k.loading && g5k.row_count == 5000, 5000);
                int64 dt = GLib.get_monotonic_time () - t0;
                g5k.dispose_vm ();
                drain_pending ();
                return dt;
            }, runs);

            services.shutdown ();
        } catch (GLib.FileError e) {
            error (e.message);
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_perf_branches_8k_tree_and_filter () {
        var rb = new RepoBuilder ();
        string repo = rb.build_empty ();
        rb.commit_file (repo, "readme.txt", "hello\n", "Initial commit");
        string head_oid = rb.git (repo, { "rev-parse", "HEAD" }).strip ();
        var stream = new GLib.StringBuilder ();
        for (int i = 0; i < 3000; i++) {
            stream.append_printf ("reset refs/heads/branch-%04d\nfrom %s\n\n", i, head_oid);
        }
        for (int i = 0; i < 5000; i++) {
            stream.append_printf ("reset refs/tags/v%04d\nfrom %s\n\n", i, head_oid);
        }
        try {
            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
            );
            launcher.set_cwd (repo);
            var proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            string o, er;
            proc.communicate_utf8 (stream.str, null, out o, out er);
            assert (proc.get_successful ());
        } catch (GLib.Error e) {
            error (e.message);
        }

        string cfg = make_perf_tmp ("nogit-perf-br-");
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig = nav.services;
        nav.services = services;
        try {
            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_perf ("8k refs loaded", () => session != null && session.refs != null && !session.is_refreshing, 30000);

            int runs = PerfBudget.configured_runs ();
            var vm_samples = new int64[runs];
            var build_samples = new int64[runs];
            var filter_samples = new int64[runs];
            for (int i = 0; i < runs; i++) {
                int64 t0 = GLib.get_monotonic_time ();
                var bvm = new BranchesPanelViewModel (session);
                vm_samples[i] = GLib.get_monotonic_time () - t0;
                assert (bvm.local_branches.get_n_items () >= 3000);
                assert (bvm.tags.get_n_items () == 5000);

                int64 b0 = GLib.get_monotonic_time ();
                var lv = new Gtk.ListView (null, null);
                PanelRows.bind_branches_with_groups (lv, bvm);
                build_samples[i] = GLib.get_monotonic_time () - b0;

                var filter_exp = new Gtk.PropertyExpression (typeof (BranchRow), null, "name");
                var sf = new Gtk.StringFilter (filter_exp);
                sf.set_match_mode (Gtk.StringFilterMatchMode.SUBSTRING);
                var flm = new Gtk.FilterListModel (bvm.local_branches, sf);
                int64 f0 = GLib.get_monotonic_time ();
                sf.set_search ("branch-299");
                filter_samples[i] = GLib.get_monotonic_time () - f0;
                assert (flm.get_n_items () == 10);

                lv.set_model (null);
                bvm.dispose_vm ();
            }
            PerfBudget.assert_within ("branches_8k_vm_init", 200 * 1000, vm_samples);
            PerfBudget.assert_within ("branches_8k_tree_build", 50 * 1000, build_samples);
            PerfBudget.assert_within ("branches_8k_filter", 50 * 1000, filter_samples);
            services.sessions.release (session);
        } finally {
            services.shutdown ();
            nav.services = orig;
            rb.cleanup ();
            rm_perf_tree (cfg);
        }
    }

    private static void test_perf_submodules_30_tree_and_settle () {
        var rb = new RepoBuilder ();
        string cfg = make_perf_tmp ("nogit-perf-sm-");
        try {
            string leaf_bare = rb.new_dir ("leaf.git");
            rb.git (leaf_bare, { "init", "--bare" });
            string leaf_seed = rb.build_empty ();
            rb.commit_file (leaf_seed, "leaf.txt", "l\n", "Leaf");
            string leaf_br = rb.git (leaf_seed, { "symbolic-ref", "--short", "HEAD" }).strip ();
            rb.git (leaf_seed, { "remote", "add", "origin", "file://" + leaf_bare });
            rb.git (leaf_seed, { "push", "-u", "origin", leaf_br });
            rb.git (leaf_bare, { "symbolic-ref", "HEAD", "refs/heads/" + leaf_br });

            string[] mid_urls = new string[6];
            for (int m = 0; m < 6; m++) {
                string mid_bare = rb.new_dir ("mid%d.git".printf (m));
                rb.git (mid_bare, { "init", "--bare" });
                string mid_seed = rb.build_empty ();
                rb.commit_file (mid_seed, "m.txt", "m\n", "Mid %d".printf (m));
                string mid_br = rb.git (mid_seed, { "symbolic-ref", "--short", "HEAD" }).strip ();
                rb.git (mid_seed, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + leaf_bare, "n1" });
                rb.git (mid_seed, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + leaf_bare, "n2" });
                rb.git (mid_seed, { "commit", "-m", "Add 2 nested" });
                rb.git (mid_seed, { "remote", "add", "origin", "file://" + mid_bare });
                rb.git (mid_seed, { "push", "-u", "origin", mid_br });
                rb.git (mid_bare, { "symbolic-ref", "HEAD", "refs/heads/" + mid_br });
                mid_urls[m] = "file://" + mid_bare;
            }

            string parent = rb.build_empty ();
            rb.commit_file (parent, "root.txt", "r\n", "Root");
            for (int m = 0; m < 6; m++) {
                rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", mid_urls[m], "grp/mid%d".printf (m) });
            }
            for (int d = 0; d < 12; d++) {
                rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + leaf_bare, "leaf/sub%02d".printf (d) });
            }
            rb.git (parent, { "commit", "-m", "Add 30 submodules" });
            rb.git (parent, { "config", "protocol.file.allow", "always" });

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (new CliBackend (), settings, cfg, 0, true, false);
            services.registry.add (parent);
            RepositorySession? session = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path (parent), null, (o, r) => {
                    try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            wait_perf ("30 submodules loaded", () => session != null && session.submodules != null && session.submodules.size == 18, 15000);

            int runs = PerfBudget.configured_runs ();
            var tree_samples = new int64[runs];
            var settle_stalls = new int64[runs];
            for (int i = 0; i < runs; i++) {
                int64 t0 = GLib.get_monotonic_time ();
                var rvm = new RepositoriesPanelViewModel (services, session);
                tree_samples[i] = GLib.get_monotonic_time () - t0;
                assert (rvm.find_submodule_row ("grp/mid5/n2") != null);

                var meter = new PerfStallMeter ();
                meter.start ();
                WatchHelpers.settle (120);
                meter.stop ();
                settle_stalls[i] = meter.max_gap_us;
                rvm.dispose_vm ();
            }
            PerfBudget.assert_within ("submodules_30_tree_build", 300 * 1000, tree_samples);
            PerfBudget.assert_within ("submodules_30_settle_stall", PerfMonitor.STALL_THRESHOLD_US, settle_stalls);
            services.shutdown ();
        } finally {
            rm_perf_tree (cfg);
            rb.cleanup ();
        }
    }

    private static void test_perf_conflict_solver_10k_and_rebase_500 () {
        var rb = new RepoBuilder ();
        string cfg = make_perf_tmp ("nogit-perf-hist-");
        var sandbox = new WindowTestSandbox ("sg-perf-hist-");
        var nav = Navigator.get_default ();
        var orig = nav.services;
        try {
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
            services.sessions.release_grace_ms = 0;
            nav.services = services;

            // 1. 10k-line / 200-region Conflict Solver
            string large_repo = rb.build_empty ();
            var base_sb = new GLib.StringBuilder ();
            var ours_sb = new GLib.StringBuilder ();
            var theirs_sb = new GLib.StringBuilder ();
            for (int r = 0; r < 200; r++) {
                ours_sb.append_printf ("ours-region-%03d\n", r);
                theirs_sb.append_printf ("theirs-region-%03d\n", r);
                base_sb.append_printf ("base-region-%03d\n", r);
                for (int pad = 0; pad < 47; pad++) {
                    string line = "shared-line-%03d-%02d\n".printf (r, pad);
                    base_sb.append (line);
                    ours_sb.append (line);
                    theirs_sb.append (line);
                }
            }
            rb.commit_file (large_repo, "huge.txt", base_sb.str, "Base huge");
            rb.git (large_repo, { "checkout", "-b", "other" });
            rb.commit_file (large_repo, "huge.txt", theirs_sb.str, "Theirs huge");
            rb.git (large_repo, { "checkout", "main" });
            rb.commit_file (large_repo, "huge.txt", ours_sb.str, "Ours huge");
            rb.git (large_repo, { "merge", "other" }, null, null, true);

            RepositorySession? lsess = null;
            services.open_repository.begin (File.new_for_path (large_repo), null, (o, r) => {
                try { lsess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_perf ("large conflict repo opened", () => lsess != null && lsess.state == RepoState.MERGING);

            var wt_win = nav.build_window_for ("working_tree_window", make_test_app (),
                new ViewContext (services, lsess, false));
            wt_win.present ();
            var wt_view = View.for_window (wt_win) as MainWindowView;
            wait_perf ("wt settled", () => wt_view != null && !lsess.is_refreshing && !wt_view.changes_vm.busy);
            drain_pending ();

            int runs = PerfBudget.configured_runs ();
            var open_samples = new int64[runs];
            var doc_samples = new int64[runs];
            var edit_stalls = new int64[runs];
            for (int iter = 0; iter < runs; iter++) {
                if (iter > 0) {
                    rb.git (large_repo, { "merge", "--abort" });
                    rb.git (large_repo, { "merge", "other" }, null, null, true);
                    wait_perf ("wt settled iter", () => !lsess.is_refreshing && !wt_view.changes_vm.busy);
                    drain_pending ();
                }
                int64 t0 = GLib.get_monotonic_time ();
                var cs_win = nav.build_window_for (
                    "conflict_solver", null,
                    (new ViewContext (services, lsess, false)).for_child (new FileTarget ("huge.txt"))
                );
                cs_win.present ();
                open_samples[iter] = GLib.get_monotonic_time () - t0;
                var cs_view = View.for_window (cs_win) as ConflictSolverView;
                wait_perf ("200 regions parsed",
                    () => cs_view != null && !cs_view.view_model.loading && cs_view.view_model.document != null
                       && cs_view.view_model.document.region_count == 200);
                doc_samples[iter] = GLib.get_monotonic_time () - t0;
                drain_window (cs_win);
                WatchHelpers.settle (20);
                drain_pending ();

                var meter = new PerfStallMeter ();
                meter.start ();
                var next_btn = View.builder_of (cs_win).get_object ("conflict_solver_next_btn") as Gtk.Button;
                for (int i = 0; i < 10; i++) {
                    if (next_btn != null) {
                        next_btn.clicked ();
                    }
                    cs_view.view_model.take_region (i, (i % 2 == 0) ? ConflictChoice.CURRENT : ConflictChoice.INCOMING);
                    drain_pending ();
                }
                bool saved = false;
                cs_view.view_model.save.begin (false, (o, r) => { saved = cs_view.view_model.save.end (r); });
                wait_perf ("huge.txt saved", () => saved);
                meter.stop ();
                edit_stalls[iter] = meter.max_gap_us;

                cs_view = null;
                cs_win.close ();
                drain_pending ();
            }
            PerfBudget.assert_within ("conflict_solver_10k_open", 300 * 1000, open_samples);
            PerfBudget.assert_within ("conflict_solver_10k_doc", 800 * 1000, doc_samples);
            PerfBudget.assert_within ("conflict_solver_10k_edit_stall", PerfMonitor.STALL_THRESHOLD_US, edit_stalls);

            wt_win.close ();
            drain_pending ();
            services.sessions.release (lsess);
            drain_pending ();

            // 2. 500-commit fast-import rebase stall budget (fresh repo per sample so loose objects don't accumulate)
            int rb_iter = 0;
            PerfBudget.check ("rebase_500_commits_stall", PerfMonitor.STALL_THRESHOLD_US, () => {
                string rb_repo = rb.new_dir ("perf-rb-%d".printf (rb_iter++));
                rb.git (rb_repo, { "init", "-b", "main" });
                rb.commit_file (rb_repo, "file_topic-500.txt", "seed\n", "Root");
                string root_oid = rb.git (rb_repo, { "rev-parse", "HEAD" }).strip ();
                fast_import_commits (rb_repo, "main", 1, 5, root_oid, true);
                rb.git (rb_repo, { "branch", "topic-500", root_oid });
                fast_import_commits (rb_repo, "topic-500", 1000, 500, root_oid, true);
                rb.git (rb_repo, { "checkout", "topic-500" });

                RepositorySession? rsess = null;
                services.open_repository.begin (File.new_for_path (rb_repo), null, (o, r) => {
                    try { rsess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
                });
                wait_perf ("500-commit repo ready", () => rsess != null && rsess.head != null && !rsess.is_refreshing);
                WatchHelpers.settle (50);
                drain_pending ();

                var meter = new PerfStallMeter ();
                meter.start ();
                OpOutcome? rb_out = null;
                rsess.operations.rebase.begin (new RebaseRequest () { upstream = "main" }, (o, r) => {
                    rb_out = rsess.operations.rebase.end (r);
                });
                wait_perf ("500-commit rebase done", () => rb_out != null && !rsess.operations.busy && !rsess.is_refreshing, 30000);
                meter.stop ();
                assert (rb_out.ok);
                services.sessions.release (rsess);
                drain_pending ();
                return meter.max_gap_us;
            }, runs);

            services.shutdown ();
        } catch (GLib.Error e) {
            error ("test_perf_conflict_solver_10k_and_rebase_500 failed: %s", e.message);
        } finally {
            nav.services = orig;
            rb.cleanup ();
            rm_perf_tree (cfg);
            sandbox.cleanup ();
        }
    }

    private static void test_perf_remote_20k_clone_and_500_fetch_stall () {
        var rb = new RepoBuilder ();
        string cfg = make_perf_tmp ("nogit-perf-rem-");
        var sandbox = new WindowTestSandbox ("sg-perf-rem-");
        var nav = Navigator.get_default ();
        var orig = nav.services;
        try {
            string bare20k = rb.new_dir ("bare20k.git");
            rb.git (rb.root_tmp, { "init", "--bare", "--initial-branch=main", bare20k });
            fast_import_commits (bare20k, "main", 1, 20000);

            int runs = PerfBudget.configured_runs ();
            var clone_stalls = new int64[runs];
            var fetch_stalls = new int64[runs];
            for (int i = 0; i < runs; i++) {
                string icfg = Path.build_filename (cfg, "run-%d".printf (i));
                DirUtils.create_with_parents (icfg, 0700);
                var settings = new SettingsService (
                    Environment.get_variable ("NOGIT_SCHEMA_DIR"),
                    GLib.SettingsBackend.memory_settings_backend_new ()
                );
                var services = new AppServices (new CliBackend (), settings, icfg, 0, false, false);
                services.sessions.release_grace_ms = 0;
                nav.services = services;

                string target = Path.build_filename (rb.root_tmp, "clone20k_%d".printf (i));
                var clone_vm = new CloneViewModel (services, rb.root_tmp);
                clone_vm.url = "file://" + bare20k;
                clone_vm.set_target_dir_from_browse (target);
                clone_vm.configure_credential_helper = false;

                var meter = new PerfStallMeter ();
                meter.start ();
                RepoInfo? cloned = null;
                clone_vm.clone_succeeded.connect ((info) => { cloned = info; });
                clone_vm.start_clone.begin ();
                wait_perf ("20k clone done", () => cloned != null && !clone_vm.cloning, 45000);
                meter.stop ();
                clone_stalls[i] = meter.max_gap_us;
                clone_vm.dispose_vm ();

                RepositorySession? session = null;
                services.open_repository.begin (File.new_for_path (target), null, (o, r) => {
                    try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
                });
                wait_perf ("20k session ready", () => session != null && session.head != null && !session.is_refreshing, 25000);
                var ctx = new ViewContext (services, session, false);
                var app = make_test_app ();
                var wt_win = nav.build_window_for ("working_tree_window", app, ctx);
                var log_win = nav.build_window_for ("log_window", app, ctx);
                wt_win.present ();
                log_win.present ();
                var log_view = View.for_window (log_win) as MainWindowView;
                wait_perf ("20k windows loaded",
                    () => !session.is_refreshing
                       && (!log_view.graph_vm.loading || log_view.graph_vm.stream_paused)
                       && log_view.graph_vm.commit_count >= 20000, 25000);
                drain_window (wt_win);
                drain_window (log_win);
                WatchHelpers.settle (100);
                drain_pending ();

                string tip_oid = rb.git (bare20k, { "rev-parse", "refs/heads/main" }).strip ();
                fast_import_commits (bare20k, "main", 20001 + i * 500, 500, tip_oid);
                string new_tip_oid = rb.git (bare20k, { "rev-parse", "refs/heads/main" }).strip ();
                WatchHelpers.settle (50);
                drain_pending ();

                meter.start ();
                log_win.activate_action ("repo.fetch", null);
                wait_perf ("20k fetch done", () => {
                    if (session.operations.network_busy || session.is_refreshing) {
                        return false;
                    }
                    if (session.refs == null) {
                        return false;
                    }
                    foreach (var rf in session.refs) {
                        if (rf.full_name == "refs/remotes/origin/main" && rf.peeled.hex == new_tip_oid) {
                            return true;
                        }
                    }
                    return false;
                }, 25000);
                meter.stop ();
                fetch_stalls[i] = meter.max_gap_us;

                wt_win.close ();
                log_win.close ();
                drain_pending ();
                services.sessions.release (session);
                services.shutdown ();
                WatchHelpers.settle (50);
                rm_perf_tree (icfg);
            }
            PerfBudget.assert_within ("remote_20k_clone_stall", PerfMonitor.STALL_THRESHOLD_US, clone_stalls);
            PerfBudget.assert_within ("remote_500_fetch_stall", PerfMonitor.STALL_THRESHOLD_US, fetch_stalls);
        } catch (GLib.Error e) {
            error ("test_perf_remote_20k_clone_and_500_fetch_stall failed: %s", e.message);
        } finally {
            nav.services = orig;
            rb.cleanup ();
            rm_perf_tree (cfg);
            sandbox.cleanup ();
        }
    }

    private static void test_perf_local_6k_ops_and_5k_switch_stall () {
        var rb = new RepoBuilder ();
        string cfg = make_perf_tmp ("nogit-perf-loc-");
        var sandbox = new WindowTestSandbox ("sg-perf-loc-");
        var nav = Navigator.get_default ();
        var orig = nav.services;
        try {
            string repo = rb.build_empty ();
            rb.commit_file (repo, "init.txt", "init\n", "Initial");
            import_branch_files (repo, "perf-a", "branch-a", 5000, 1700001000);
            import_branch_files (repo, "perf-b", "branch-b", 5000, 1700002000);
            rb.git (repo, { "checkout", "-f", "perf-a" });
            string perf_a_tip = rb.git (repo, { "rev-parse", "HEAD" }).strip ();

            int bulk_count = 6000;
            var bulk_paths = new Gee.ArrayList<string> ();
            for (int i = 0; i < bulk_count; i++) {
                string rel = "bulk/f%04d.txt".printf (i);
                bulk_paths.add (rel);
                rb.write_text (repo, rel, "bulk-%04d\n".printf (i));
            }

            var settings = new SettingsService (
                Environment.get_variable ("NOGIT_SCHEMA_DIR"),
                GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
            nav.services = services;
            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_perf ("6k untracked opened", () => session != null && session.status != null && !session.is_refreshing, 30000);

            var ctx = new ViewContext (services, session, false);
            var app = make_test_app ();
            var wt_win = nav.build_window_for ("working_tree_window", app, ctx);
            var log_win = nav.build_window_for ("log_window", app, ctx);
            wt_win.present ();
            log_win.present ();
            var wt_view = View.for_window (wt_win) as MainWindowView;
            var log_view = View.for_window (log_win) as MainWindowView;
            wait_perf ("large wt loaded",
                () => !session.is_refreshing
                   && !log_view.graph_vm.loading
                   && log_view.details_vm.has_commit
                   && log_view.files_vm.total_count == 5000
                   && !wt_view.changes_vm.busy
                   && !log_view.changes_vm.busy
                   && wt_view.working_tree_vm.changed_count == bulk_count, 30000);
            drain_window (wt_win);
            drain_window (log_win);
            WatchHelpers.settle (150);

            int runs = PerfBudget.configured_runs ();
            var stage_stalls = new int64[runs];
            var unstage_stalls = new int64[runs];
            var commit_stalls = new int64[runs];
            var discard_stalls = new int64[runs];
            var switch_stalls = new int64[runs];
            for (int iter = 0; iter < runs; iter++) {
                if (iter > 0) {
                    rb.git (repo, { "checkout", "-f", "perf-a" });
                    rb.git (repo, { "reset", "--hard", perf_a_tip });
                    for (int i = 0; i < bulk_count; i++) {
                        rb.write_text (repo, bulk_paths.get (i), "bulk-%04d\n".printf (i));
                    }
                    bool refreshed = false;
                    session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                        session.refresh_now.end (r);
                        refreshed = true;
                    });
                    wait_perf ("re-seeded 6k untracked",
                        () => refreshed && !session.is_refreshing
                           && !log_view.graph_vm.loading
                           && log_view.details_vm.has_commit
                           && log_view.files_vm.total_count == 5000
                           && !wt_view.changes_vm.busy
                           && !log_view.changes_vm.busy
                           && wt_view.working_tree_vm.changed_count == bulk_count, 30000);
                    WatchHelpers.settle (150);
                    drain_pending ();
                }

                var meter = new PerfStallMeter ();
                meter.start ();
                OpOutcome? st_out = null;
                session.operations.stage.begin (bulk_paths, (o, r) => { st_out = session.operations.stage.end (r); });
                wait_perf ("stage 6k", () => st_out != null && !session.operations.busy && wt_view.working_tree_vm.staged_count == bulk_count, 30000);
                meter.stop ();
                stage_stalls[iter] = meter.max_gap_us;
                WatchHelpers.settle (40);
                drain_pending ();

                meter.start ();
                OpOutcome? un_out = null;
                session.operations.unstage.begin (bulk_paths, (o, r) => { un_out = session.operations.unstage.end (r); });
                wait_perf ("unstage 6k", () => un_out != null && !session.operations.busy && wt_view.working_tree_vm.staged_count == 0, 30000);
                meter.stop ();
                unstage_stalls[iter] = meter.max_gap_us;
                WatchHelpers.settle (40);
                drain_pending ();

                st_out = null;
                session.operations.stage.begin (bulk_paths, (o, r) => { st_out = session.operations.stage.end (r); });
                wait_perf ("re-stage 6k",
                    () => st_out != null && !session.operations.busy && !session.is_refreshing
                       && !wt_view.changes_vm.busy && !log_view.changes_vm.busy
                       && wt_view.working_tree_vm.staged_count == bulk_count, 30000);
                WatchHelpers.settle (80);
                drain_pending ();

                meter.start ();
                OpOutcome? cm_out = null;
                session.operations.commit.begin (new CommitRequest () { message = "Commit 6k %d".printf (iter) }, (o, r) => {
                    cm_out = session.operations.commit.end (r);
                });
                wait_perf ("commit 6k",
                    () => cm_out != null && !session.operations.busy && !session.is_refreshing
                       && !log_view.graph_vm.loading && wt_view.working_tree_vm.staged_count == 0, 30000);
                meter.stop ();
                commit_stalls[iter] = meter.max_gap_us;
                WatchHelpers.settle (60);
                drain_pending ();

                for (int i = 0; i < bulk_count; i++) {
                    rb.write_text (repo, bulk_paths.get (i), "bulk-v2-%04d\n".printf (i));
                }
                bool disc_refreshed = false;
                session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
                    session.refresh_now.end (r);
                    disc_refreshed = true;
                });
                wait_perf ("modified refreshed",
                    () => disc_refreshed && !session.is_refreshing && !wt_view.changes_vm.busy
                       && wt_view.working_tree_vm.changed_count == bulk_count, 30000);
                WatchHelpers.settle (60);
                drain_pending ();

                meter.start ();
                OpOutcome? ds_out = null;
                session.operations.discard.begin (bulk_paths, false, (o, r) => { ds_out = session.operations.discard.end (r); });
                wait_perf ("discard 6k",
                    () => ds_out != null && !session.operations.busy && !session.is_refreshing
                       && !wt_view.changes_vm.busy && !log_view.changes_vm.busy
                       && wt_view.working_tree_vm.changed_count == 0, 30000);
                meter.stop ();
                discard_stalls[iter] = meter.max_gap_us;
                WatchHelpers.settle (250);
                wait_perf ("settled before switch 5k",
                    () => !session.is_refreshing && !wt_view.changes_vm.busy && !log_view.changes_vm.busy, 30000);
                drain_pending ();

                meter.start ();
                OpOutcome? sw_out = null;
                session.operations.switch_to.begin (new SwitchTarget.local ("perf-b"), false, false, (o, r) => {
                    sw_out = session.operations.switch_to.end (r);
                });
                wait_perf ("switch 5k",
                    () => sw_out != null && !session.operations.busy && !session.is_refreshing
                       && !log_view.graph_vm.loading && session.head.branch == "perf-b", 30000);
                meter.stop ();
                switch_stalls[iter] = meter.max_gap_us;
                WatchHelpers.settle (250);
                drain_pending ();
            }
            PerfBudget.assert_within ("local_6k_stage_stall", PerfMonitor.STALL_THRESHOLD_US, stage_stalls);
            PerfBudget.assert_within ("local_6k_unstage_stall", PerfMonitor.STALL_THRESHOLD_US, unstage_stalls);
            PerfBudget.assert_within ("local_6k_commit_stall", PerfMonitor.STALL_THRESHOLD_US, commit_stalls);
            PerfBudget.assert_within ("local_6k_discard_stall", PerfMonitor.STALL_THRESHOLD_US, discard_stalls);
            PerfBudget.assert_within ("local_5k_switch_stall", PerfMonitor.STALL_THRESHOLD_US, switch_stalls);

            wt_win.close ();
            log_win.close ();
            services.shutdown ();
        } catch (GLib.Error e) {
            error ("test_perf_local_6k_ops_and_5k_switch_stall failed: %s", e.message);
        } finally {
            nav.services = orig;
            rb.cleanup ();
            rm_perf_tree (cfg);
            sandbox.cleanup ();
        }
    }

    private static void test_perf_advanced_targets_and_agent_stream () {
        var rb = new RepoBuilder ();
        string cfg = make_perf_tmp ("nogit-perf-adv-");
        var sandbox = new WindowTestSandbox ("sg-perf-adv-");
        var nav = Navigator.get_default ();
        var orig = nav.services;
        try {
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (new CliBackend (), settings, cfg, 0, true, false);
            nav.services = services;

            // 1. 20k InvestigateViewModel blame
            string inv_repo = rb.new_dir ("perf-adv-inv");
            rb.git (inv_repo, { "init", "-b", "main" });
            var sb20k = new GLib.StringBuilder ();
            for (int i = 1; i <= 20000; i++) {
                sb20k.append_printf ("// line %05d shared implementation token=%d\n", i, i % 97);
            }
            rb.commit_file (inv_repo, "huge20k.vala", sb20k.str, "Initial 20k lines");
            RepositorySession? inv_sess = null;
            services.open_repository.begin (File.new_for_path (inv_repo), null, (o, r) => {
                try { inv_sess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_perf ("adv inv repo ready", () => inv_sess != null && !inv_sess.is_refreshing);

            int runs = PerfBudget.configured_runs ();
            PerfBudget.check ("advanced_investigate_20k_blame", 500 * 1000, () => {
                int64 t0 = GLib.get_monotonic_time ();
                var ivm = new InvestigateViewModel (inv_sess, settings,
                    new FileTarget ("huge20k.vala", null, null, false, false, 100, 149));
                wait_perf ("20k blame loaded", () => ivm.current_blame != null && ivm.current_blame.lines.length == 20000);
                int64 dt = GLib.get_monotonic_time () - t0;
                ivm.cancel_active ();
                ivm.dispose_vm ();
                return dt;
            }, runs);

            // 2. 5k Recyclable Commits load
            string r5k_repo = rb.new_dir ("perf-adv-r5k");
            rb.git (r5k_repo, { "init", "-b", "main" });
            rb.commit_file (r5k_repo, "r.txt", "0\n", "Zero");
            string c0 = rb.git (r5k_repo, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (r5k_repo, "r.txt", "1\n", "Orphan 1");
            string c1 = rb.git (r5k_repo, { "rev-parse", "HEAD" }).strip ();
            rb.git (r5k_repo, { "reset", "--hard", c0 });
            var rsb = new GLib.StringBuilder ();
            for (int i = 0; i < 4998; i++) {
                rsb.append_printf ("%s %s Perf <p@e> 170000%04d +0000\tcheckout: step %d\n", c0, c1, i, i);
            }
            rsb.append_printf ("%s %s Perf <p@e> 1700005000 +0000\treset: moving to HEAD~1\n", c1, c0);
            try {
                GLib.FileUtils.set_contents (Path.build_filename (r5k_repo, ".git", "logs", "HEAD"), rsb.str);
            } catch (GLib.FileError e) {
                error (e.message);
            }

            RepositorySession? r5k_sess = null;
            services.open_repository.begin (File.new_for_path (r5k_repo), null, (o, r) => {
                try { r5k_sess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_perf ("5k reflog ready", () => r5k_sess != null && !r5k_sess.is_refreshing);

            PerfBudget.check ("advanced_recyclable_5k", 300 * 1000, () => {
                int64 t0 = GLib.get_monotonic_time ();
                var rlm = new ReflogListViewModel (r5k_sess);
                wait_perf ("5k recyclable tips", () => !rlm.loading && rlm.recyclable_tips.get_n_items () >= 1);
                int64 dt = GLib.get_monotonic_time () - t0;
                rlm.dispose_vm ();
                return dt;
            }, runs);

            // 3. 1,000 agent events through open Agent window
            settings.set_provider_enabled ("claude", true);
            services.agents.use_fake_provider = true;
            var agent_win = nav.build_window_for ("agent_window", make_test_app (), new ViewContext (services, inv_sess, false));
            agent_win.present ();
            drain_pending ();
            var av = View.for_window (agent_win) as AgentWindowView;
            var new_c_btn = View.builder_of (agent_win).get_object ("agent_new_claude_btn") as Gtk.Button;
            assert (new_c_btn != null && new_c_btn.get_sensitive ());
            new_c_btn.clicked ();
            wait_perf ("agent session ready", () => av != null && av.active_tab_vm != null && av.active_tab_vm.selected_session != null);
            var sess_obj = av.active_tab_vm.selected_session.session;

            PerfBudget.check ("agent_window_1000_events_stall", PerfMonitor.STALL_THRESHOLD_US, () => {
                var meter = new PerfStallMeter ();
                meter.start ();
                for (int i = 0; i < 1000; i++) {
                    services.agents.session_event (sess_obj, new AgentEvent (
                        AgentEventKind.TEXT_MESSAGE, "Chunk %d".printf (i), null, null, null, null, false, "perf-sid"
                    ));
                    if (i % 50 == 0) {
                        drain_pending ();
                    }
                }
                drain_pending ();
                meter.stop ();
                return meter.max_gap_us;
            }, runs);
            agent_win.close ();
            drain_pending ();

            // 4. 1,000 events emitted at full pipe speed from AgentProcess
            PerfBudget.check ("agent_process_1k_stream_stall", 50 * 1000, () => {
                var prov = new PerfShellProvider ({
                    "/bin/bash", "-c",
                    "for i in $(seq 1 1000); do printf '{\"type\":\"assistant\",\"message\":{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"line-'\"$i\"'\"}]}}\\n'; done"
                }, new ClaudeCodeProvider ());
                var proc = new AgentProcess (prov, new AgentRunRequest ());
                int count = 0;
                bool done = false;
                proc.event_received.connect ((ev) => {
                    if (ev.kind == AgentEventKind.TEXT_MESSAGE) {
                        count++;
                    }
                });
                proc.exited.connect ((s, t) => { done = true; });
                var meter = new PerfStallMeter ();
                meter.start ();
                try {
                    proc.start ();
                } catch (GLib.Error e) {
                    error (e.message);
                }
                wait_perf ("1000 agent events delivered", () => done && count == 1000, 10000);
                meter.stop ();
                assert (count == 1000);
                return meter.max_gap_us;
            }, runs);

            services.shutdown ();
        } catch (GLib.Error e) {
            error ("test_perf_conflict_solver_10k_and_rebase_500 failed: %s", e.message);
        } finally {
            nav.services = orig;
            rb.cleanup ();
            rm_perf_tree (cfg);
            sandbox.cleanup ();
        }
    }

    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);

        Test.add_func ("/perf/similarity_20k", test_perf_similarity_20k);
        Test.add_func ("/perf/graph_layout_100k", test_perf_graph_layout_100k);
        Test.add_func ("/perf/cli_stage_6000_files_stall", test_perf_cli_stage_6000_files_stall);
        Test.add_func ("/perf/investigate_20k_and_reflog_5k_vm", test_perf_investigate_20k_and_reflog_5k_vm);
        Test.add_func ("/perf/branches_8k_tree_and_filter", test_perf_branches_8k_tree_and_filter);
        Test.add_func ("/perf/submodules_30_tree_and_settle", test_perf_submodules_30_tree_and_settle);
        Test.add_func ("/perf/conflict_solver_10k_and_rebase_500", test_perf_conflict_solver_10k_and_rebase_500);
        Test.add_func ("/perf/remote_20k_clone_and_500_fetch_stall", test_perf_remote_20k_clone_and_500_fetch_stall);
        Test.add_func ("/perf/local_6k_ops_and_5k_switch_stall", test_perf_local_6k_ops_and_5k_switch_stall);
        Test.add_func ("/perf/advanced_targets_and_agent_stream", test_perf_advanced_targets_and_agent_stream);

        return Test.run ();
    }
}
