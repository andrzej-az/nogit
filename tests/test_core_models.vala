using NoGit.Core;

namespace NoGitTests {

    private static void test_oid () {
        string sha1_upper = "4E1167F1ABCDEF0123456789ABCDEF0123456789";
        Oid? parsed = Oid.parse (sha1_upper);
        assert (parsed != null);
        assert (parsed.hex == sha1_upper.ascii_down ());
        assert (parsed.short_hex () == "4e1167f1");
        assert (parsed.short_hex (12) == "4e1167f1abcd");
        assert (parsed.short_hex (100) == parsed.hex);
        assert (parsed.short_hex (0) == "");
        assert (!parsed.is_null ());

        string sha256 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
        Oid? parsed256 = Oid.parse (sha256);
        assert (parsed256 != null);
        assert (parsed256.hex == sha256);
        assert (!parsed256.is_null ());

        Oid? null_sha1 = Oid.parse (string.nfill (40, '0'));
        assert (null_sha1 != null);
        assert (null_sha1.is_null ());

        Oid? null_sha256 = Oid.parse (string.nfill (64, '0'));
        assert (null_sha256 != null);
        assert (null_sha256.is_null ());

        assert (Oid.parse ("") == null);
        assert (Oid.parse ("4e1167f1") == null);
        assert (Oid.parse (string.nfill (39, 'a')) == null);
        assert (Oid.parse (string.nfill (41, 'a')) == null);
        assert (Oid.parse (string.nfill (39, 'a') + "z") == null);
        assert (Oid.parse (" " + string.nfill (40, 'a')) == null);

        Oid? a = Oid.parse (sha1_upper);
        Oid? b = Oid.parse (sha1_upper.ascii_down ());
        assert (Oid.equal (a, b));
        assert (Oid.hash (a) == Oid.hash (b));
        assert (!Oid.equal (a, parsed256));
        assert (!Oid.equal (a, null));
        assert (Oid.equal (null, null));

        var map = new Gee.HashMap<Oid?, string> (
            (Gee.HashDataFunc<Oid?>) Oid.hash,
            (Gee.EqualDataFunc<Oid?>) Oid.equal
        );
        map.set (a, "first");
        assert (map.has_key (b));
        assert (map.get (b) == "first");
    }

    private static void test_git_version () {
        GitVersion? v1 = GitVersion.parse ("git version 2.38.0");
        assert (v1 != null);
        assert (v1.major == 2 && v1.minor == 38 && v1.patch == 0);
        assert (v1.at_least (2, 38, 0));
        assert (v1.at_least (2, 37, 9));
        assert (!v1.at_least (2, 38, 1));
        assert (!v1.at_least (2, 39, 0));
        assert (!v1.at_least (3, 0, 0));

        GitVersion? v2 = GitVersion.parse ("git version 2.56.1.windows.1\n");
        assert (v2 != null);
        assert (v2.major == 2 && v2.minor == 56 && v2.patch == 1);
        assert (v2.at_least (2, 38));

        GitVersion? v3 = GitVersion.parse ("git version 2.40.0-rc1");
        assert (v3 != null);
        assert (v3.major == 2 && v3.minor == 40 && v3.patch == 0);

        GitVersion? v4 = GitVersion.parse ("2.38");
        assert (v4 != null);
        assert (v4.major == 2 && v4.minor == 38 && v4.patch == 0);

        assert (GitVersion.parse ("") == null);
        assert (GitVersion.parse ("git version foo") == null);
        assert (GitVersion.parse ("2") == null);
    }

    private static void test_path_util () {
        assert (PathUtil.unquote_c ("plain/path.txt") == "plain/path.txt");
        assert (PathUtil.unquote_c ("\"a/tab\\there\"") == "a/tab\there");
        assert (PathUtil.unquote_c ("\"a/line\\nbreak\"") == "a/line\nbreak");
        assert (PathUtil.unquote_c ("\"a/quote\\\"and\\\\slash\"") == "a/quote\"and\\slash");
        assert (PathUtil.unquote_c ("\"\\305\\276lu\\305\\245ou\\304\\215k\\303\\275.txt\"") == "žluťoučký.txt");

        GLib.Bytes? raw_bytes;
        string valid = PathUtil.decode_bytes ("žluťoučký.txt".data, out raw_bytes);
        assert (valid == "žluťoučký.txt");
        assert (raw_bytes == null);

        uint8[] latin1 = { (uint8) 'c', (uint8) 'a', (uint8) 'f', (uint8) 0xe9 };
        string invalid = PathUtil.decode_bytes (latin1, out raw_bytes);
        assert (invalid.validate ());
        assert (raw_bytes != null);
        assert (raw_bytes.get_size () == 4);
        assert (raw_bytes.get_data ()[3] == 0xe9);

        GLib.Bytes? q_raw;
        string q_invalid = PathUtil.unquote_c_to_path ("\"caf\\351\"", out q_raw);
        assert (q_invalid.validate ());
        assert (q_raw != null);
        assert (q_raw.get_data ()[3] == 0xe9);
    }

    private static void test_config_snapshot () {
        var entries = new Gee.ArrayList<ConfigEntry> ();
        entries.add (new ConfigEntry (ConfigScope.SYSTEM, "file:/etc/gitconfig", "core.autocrlf", "true"));
        entries.add (new ConfigEntry (ConfigScope.GLOBAL, "file:/home/u/.gitconfig", "user.name", "Alice"));
        entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "user.name", "Bob"));
        entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*"));
        entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.origin.fetch", "+refs/tags/*:refs/tags/*"));
        entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "core.bare", "false"));
        entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "custom.flag", null));

        var cfg = new ConfigSnapshot (entries);
        assert (cfg.get_string ("user.name") == "Bob");
        assert (cfg.get_string ("USER.NAME") == "Bob");
        assert (cfg.get_string ("missing.key") == null);
        assert (cfg.get_bool ("core.autocrlf", false) == true);
        assert (cfg.get_bool ("core.bare", true) == false);
        assert (cfg.get_bool ("custom.flag", false) == true);
        assert (cfg.get_bool ("missing.bool", true) == true);

        var all_fetch = cfg.get_all ("remote.origin.fetch");
        assert (all_fetch.size == 2);
        assert (all_fetch.get (0) == "+refs/heads/*:refs/remotes/origin/*");
        assert (all_fetch.get (1) == "+refs/tags/*:refs/tags/*");
    }

    private static void test_status_and_models () {
        var staged_only = new StatusEntry ("a.txt", null, FileStatus.ADDED, FileStatus.UNMODIFIED);
        assert (staged_only.staged);
        assert (!staged_only.unstaged);

        var unstaged_only = new StatusEntry ("b.txt", null, FileStatus.UNMODIFIED, FileStatus.MODIFIED);
        assert (!unstaged_only.staged);
        assert (unstaged_only.unstaged);

        var both = new StatusEntry ("c.txt", null, FileStatus.MODIFIED, FileStatus.MODIFIED);
        assert (both.staged);
        assert (both.unstaged);

        var untracked = new StatusEntry ("u.txt", null, FileStatus.UNMODIFIED, FileStatus.UNTRACKED);
        assert (!untracked.staged);
        assert (untracked.unstaged);

        var ignored = new StatusEntry ("i.txt", null, FileStatus.UNMODIFIED, FileStatus.IGNORED);
        assert (!ignored.staged);
        assert (!ignored.unstaged);

        var unmerged = new StatusEntry ("m.txt", null, FileStatus.UNMERGED, FileStatus.UNMERGED, ConflictKind.BOTH_MODIFIED);
        assert (!unmerged.staged);
        assert (unmerged.unstaged);

        var sig = new Signature ("Alice", "alice@example.com", new GLib.DateTime.utc (2026, 12, 3, 12, 0, 0));
        Oid oid = Oid.parse (string.nfill (40, 'a'));
        Oid p1 = Oid.parse (string.nfill (40, 'b'));
        Oid p2 = Oid.parse (string.nfill (40, 'c'));
        var parents = new Gee.ArrayList<Oid?> ();
        parents.add (p1);
        parents.add (p2);
        var c = new Commit (oid, parents, sig, sig, "Merge branch");
        assert (c.is_merge);
        assert (c.parents.size == 2);
        // Mutating original list does not mutate immutable Commit.
        parents.clear ();
        assert (c.parents.size == 2);
    }

    private static void test_async_util () {
        var loop = new GLib.MainLoop ();
        string? res = null;
        GLib.Error? err = null;

        run_worker.begin ((obj, async_res) => {
            try {
                res = run_worker.end (async_res);
            } catch (GLib.Error e) {
                err = e;
            }
            loop.quit ();
        });
        loop.run ();
        assert (err == null);
        assert (res == "ok");
    }

    private static async string run_worker () throws Error {
        return yield AsyncUtil.run_in_thread<string> (() => {
            return "ok";
        });
    }

    private static void test_worktree_investigate_and_agent_models () {
        var wt = new WorktreeInfo (
            File.new_for_path ("/tmp/wt-1"),
            Oid ("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
            "nogit/agent/fix-1234",
            false,
            false,
            false,
            true,
            "busy",
            false,
            null
        );
        assert (wt.branch == "nogit/agent/fix-1234");
        assert (!wt.is_main);
        assert (wt.is_locked);
        assert (wt.lock_reason == "busy");
        assert (wt.head != null && wt.head.hex == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");

        var sig = new Signature ("Alice", "alice@example.com", new DateTime.now_utc ());
        var parents = new Gee.ArrayList<Oid?> ();
        var cm = new Commit (
            Oid ("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"),
            parents,
            sig,
            sig,
            "subject",
            "HEAD@{0}",
            "commit: subject"
        );
        assert (cm.reflog_selector == "HEAD@{0}");
        assert (cm.reflog_message == "commit: subject");

        var hit = new InvestigateHit (cm, "src/a.vala", 10, 20, 0.85, InvestigateMatchKind.SEARCH_SIMILAR, "hello");
        assert (hit.start_line == 10 && hit.end_line == 20);
        assert (hit.similarity > 0.8 && hit.kind == InvestigateMatchKind.SEARCH_SIMILAR);

        var tip = new RecyclableTip (cm, "HEAD@{3}", "rebase: reset", 4);
        assert (tip.commits_below == 4);

        var sess = new AgentSession ("sess-1");
        sess.provider = AgentProviderId.CODEX;
        sess.provider_session_id = "prov-99";
        sess.repo_path = "/tmp/repo";
        sess.worktree_path = "/tmp/wt";
        sess.branch_name = "nogit/agent/demo-sess1";
        sess.title = "Demo Agent";
        sess.model = "o3";
        sess.effort = AgentEffort.HIGH;
        sess.sandbox = AgentSandboxMode.WORKSPACE_WRITE;
        sess.status = AgentSessionStatus.STOPPED;
        sess.composer_text = "draft prompt";
        sess.total_cost_usd = 0.125;
        sess.input_tokens = 1000;
        sess.output_tokens = 250;
        var parsed_sess = AgentSession.from_json (sess.to_json ());
        assert (parsed_sess != null);
        assert (parsed_sess.session_id == "sess-1");
        assert (parsed_sess.provider == AgentProviderId.CODEX);
        assert (parsed_sess.effort == AgentEffort.HIGH);
        assert (parsed_sess.sandbox == AgentSandboxMode.WORKSPACE_WRITE);
        assert (parsed_sess.status == AgentSessionStatus.STOPPED);
        assert (parsed_sess.composer_text == "draft prompt");
        assert (parsed_sess.output_tokens == 250);

        var ev = new AgentEvent (
            AgentEventKind.TOOL_USE,
            "Running command",
            "Bash",
            "call-1",
            "{\"cmd\":\"git status\"}",
            null,
            false,
            "prov-99",
            0.01,
            50,
            10,
            42
        );
        string jline = ev.to_json_line ();
        var parsed_ev = AgentEvent.from_json_line (jline);
        assert (parsed_ev != null);
        assert (parsed_ev.kind == AgentEventKind.TOOL_USE);
        assert (parsed_ev.tool_name == "Bash");
        assert (parsed_ev.tool_call_id == "call-1");
        assert (parsed_ev.duration_ms == 42);
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/core/oid", test_oid);
        Test.add_func ("/core/git_version", test_git_version);
        Test.add_func ("/core/path_util", test_path_util);
        Test.add_func ("/core/config_snapshot", test_config_snapshot);
        Test.add_func ("/core/status_and_models", test_status_and_models);
        Test.add_func ("/core/async_util", test_async_util);
        Test.add_func ("/core/worktree_investigate_and_agent_models", test_worktree_investigate_and_agent_models);

        return Test.run ();
    }
}
